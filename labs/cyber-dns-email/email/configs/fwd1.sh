# fwd1: partner.lab's list server for lists.partner.lab.
#   team@lists.partner.lab  a plain forward to carol@partner.lab (the envelope sender is kept)
#   news@lists.partner.lab  a newsletter list: it adds a footer and resends from news-bounces@lists.partner.lab

# ---- shared by the lab's four mail servers (the same in mta1.sh, mx1.sh, mx2.sh and fwd1.sh) ----
# Functions every mail server here uses.
# net ADDR/LEN GATEWAY: address eth1, route everything through the gateway, use the lab's resolver.
net() {
  ip link set eth1 mtu 1500
  ip addr add "$1" dev eth1
  ip route add default via "$2"
  printf 'nameserver 192.168.2.10\n' > /etc/resolv.conf
}
# postfix_base HOST DOMAIN: a Postfix that logs to /var/log/postfix.log and keeps mail in Maildirs
# under /var/mail/vhosts/<domain>/<user>/.
postfix_base() {
  mkdir -p /var/mail/vhosts
  chown -R 5000:5000 /var/mail/vhosts
  postconf -e "myhostname = $1" "mydomain = $2" 'myorigin = $mydomain' \
    'inet_interfaces = all' 'inet_protocols = ipv4' 'mydestination = localhost' \
    'mynetworks = 127.0.0.0/8' 'maillog_file = /var/log/postfix.log' 'compatibility_level = 3.6' \
    'smtpd_banner = $myhostname ESMTP' 'biff = no' 'smtp_tls_loglevel = 1' 'smtpd_tls_loglevel = 1' \
    'virtual_mailbox_base = /var/mail/vhosts' 'virtual_uid_maps = static:5000' 'virtual_gid_maps = static:5000' \
    'alias_maps = texthash:/etc/postfix/aliases' 'alias_database = texthash:/etc/postfix/aliases' \
    'maximal_backoff_time = 60s' 'minimal_backoff_time = 15s' 'queue_run_delay = 15s'
  : > /etc/postfix/aliases
}
# rspamd_base LOCAL_NETWORKS: rspamd 3.8 as a milter on 127.0.0.1:11332, offline: every module that
# would ask the internet (blocklists, fuzzy hashes, map updates) is off, and only LOCAL_NETWORKS count as
# "our own users" (rspamd skips SPF and DMARC for them).
rspamd_base() {
  mkdir -p /etc/rspamd/local.d /etc/rspamd/override.d /var/lib/rspamd /var/log/rspamd /run/rspamd
  cat > /etc/rspamd/local.d/options.inc <<CONF
local_addrs = "$1";
dns { nameserver = ["192.168.2.10"]; timeout = 2s; retransmits = 2; }
CONF
  cat > /etc/rspamd/local.d/logging.inc <<'CONF'
type = "file";
filename = "/var/log/rspamd/rspamd.log";
level = "notice";
log_format = "scan qid=$qid ip=$ip envelope_from=$smtp_from header_from=$mime_from action=$action symbols=[$symbols_params]";
CONF
  # the milter that Postfix calls; it scans in-process (self_scan), so no other scanner worker is needed
  cat > /etc/rspamd/local.d/worker-proxy.inc <<'CONF'
bind_socket = "127.0.0.1:11332";
milter = yes;
timeout = 60s;
count = 1;
upstream "local" { default = yes; self_scan = yes; }
CONF
  echo 'enabled = false;' > /etc/rspamd/local.d/worker-normal.inc
  printf 'bind_socket = "127.0.0.1:11334";\ncount = 1;\n' > /etc/rspamd/local.d/worker-controller.inc
  for m in rbl fuzzy_check phishing asn url_redirector neural reputation greylist ratelimit rspamd_update \
           history_redis replies dcc known_senders mx_check bimi elastic clickhouse metadata_exporter \
           external_services antivirus spamassassin multimap emails chartable hfilter mid whitelist mime_types; do
    echo 'enabled = false;' > /etc/rspamd/local.d/$m.conf
  done
  # no Bayes classifier: it needs Redis, which the lab doesn't run. classifier-bayes.conf changes the stock classifier,
  # statfiles and all: rspamd 4.3 refuses a statistic.conf override that leaves it with none (#2805)
  echo 'enabled = false;' > /etc/rspamd/override.d/classifier-bayes.conf
  # only the lab's own verdicts decide: no score-based reject or greylist
  printf 'reject = 500;\nadd_header = 400;\ngreylist = null;\nrewrite_subject = null;\n' > /etc/rspamd/local.d/actions.conf
  # write Authentication-Results into every message it scans
  cat > /etc/rspamd/local.d/milter_headers.conf <<'CONF'
use = ["authentication-results"];
skip_local = false;
skip_authenticated = false;
CONF
  chown -R rspamd:rspamd /var/lib/rspamd /var/log/rspamd /run/rspamd
  postconf -e 'smtpd_milters = inet:127.0.0.1:11332' 'non_smtpd_milters = inet:127.0.0.1:11332' \
    'milter_default_action = tempfail' 'milter_protocol = 6'
}
start_rspamd() {
  rspamd -u rspamd -g rspamd
  for i in $(seq 1 40); do nc -z 127.0.0.1 11332 2>/dev/null && break; sleep 0.5; done
}
start_postfix() {
  touch /var/log/postfix.log
  postfix start >/dev/null 2>&1
}
# ---- this server ----
net 192.168.7.10/24 192.168.7.1
postfix_base fwd1.lists.partner.lab lists.partner.lab
postconf -e 'mydestination = lists.partner.lab, localhost' 'smtp_tls_security_level = may' \
  'default_privs = nobody'
cat > /usr/local/bin/list-footer <<'SH'
#!/bin/sh
# The news list: read the message Postfix hands us, append the list's footer, send it on to the
# members with the list's own address as the envelope sender (as list software does).
{ cat; printf '\n-- \nYou get this because you are on news@lists.partner.lab.\n'; } |
  /usr/sbin/sendmail -i -f news-bounces@lists.partner.lab carol@partner.lab
SH
chmod 755 /usr/local/bin/list-footer
cat > /etc/postfix/aliases <<'AL'
team          carol@partner.lab
news          "|/usr/local/bin/list-footer"
news-bounces  /dev/null
AL
start_postfix
