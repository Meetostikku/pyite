# mta1: pyite.lab's outbound mail server. alice's computer (clients) hands it her mail; mta1 looks up
# each recipient domain's MX and delivers. rspamd runs as its milter (it will sign mail in the DKIM lab).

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
net 192.168.3.10/24 192.168.3.1
postfix_base mta1.pyite.lab pyite.lab
# relay for pyite.lab's own users (the clients LAN) and for this host, for nobody else
postconf -e 'mynetworks = 127.0.0.0/8 192.168.5.0/24' \
  'smtpd_relay_restrictions = permit_mynetworks, reject_unauth_destination' \
  'smtp_tls_security_level = may' 'local_header_rewrite_clients = permit_mynetworks'
# the TSIG key that lets mta1 publish its own DKIM keys on ns1 (TXT under _domainkey.pyite.lab only)
cat > /root/dkim-update.key <<'KEY'
key "mta1-dkim" { algorithm hmac-sha256; secret "Xt7az5lOH5Dpk7u9GrGix54bzGZEU4s9epGdsiFYQQQ="; };
KEY
chmod 600 /root/dkim-update.key
rspamd_base "127.0.0.0/8, 192.168.5.0/24"
start_rspamd
start_postfix
