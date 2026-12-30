# mta1: pyite.lab's mail server. alice's computer (client) hands it her mail; mta1 looks up each
# recipient domain's MX and delivers, and rspamd, its milter, signs pyite.lab's outgoing mail with DKIM.
# It is also pyite.lab's MX: alice's and dmarc-reports' mailboxes (bounces land in alice's).

# ---- shared by the lab's three mail servers (the same in mta1.sh, news.sh and mx2.sh) ----

# net ADDR/LEN: address eth1 and use the lab's validating resolver.
net() {
  sysctl -qw net.ipv6.conf.all.disable_ipv6=1
  ip link set eth1 mtu 1500
  ip addr add "$1" dev eth1
  printf 'nameserver 10.0.0.53\n' > /etc/resolv.conf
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
# mailboxes DOMAIN USER...: virtual mailboxes for USER@DOMAIN on this server
mailboxes() {
  d=$1; shift
  : > /etc/postfix/vmailbox
  for u in "$@"; do
    echo "$u@$d $d/$u/" >> /etc/postfix/vmailbox
    mkdir -p "/var/mail/vhosts/$d/$u/new" "/var/mail/vhosts/$d/$u/cur" "/var/mail/vhosts/$d/$u/tmp"
  done
  chown -R 5000:5000 /var/mail/vhosts
  postconf -e "virtual_mailbox_domains = $d" 'virtual_mailbox_maps = texthash:/etc/postfix/vmailbox'
}
# rspamd_base LOCAL_NETWORKS: rspamd 3.8 as a milter on 127.0.0.1:11332, offline: every module that
# would ask the internet (blocklists, fuzzy hashes, map updates) is off, and only LOCAL_NETWORKS count as
# "our own users" (rspamd skips SPF and DMARC for them, and signs their mail).
rspamd_base() {
  mkdir -p /etc/rspamd/local.d /etc/rspamd/override.d /var/lib/rspamd /var/log/rspamd /run/rspamd
  cat > /etc/rspamd/local.d/options.inc <<CONF
local_addrs = "$1";
dns { nameserver = ["10.0.0.53"]; timeout = 2s; retransmits = 2; }
CONF
  cat > /etc/rspamd/local.d/logging.inc <<'CONF'
type = "file";
filename = "/var/log/rspamd/rspamd.log";
level = "notice";
log_format = "scan qid=$qid ip=$ip envelope_from=$smtp_from header_from=$mime_from action=$action symbols=[$symbols_params]";
CONF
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
# mailbox (ours, from the email series): read the Maildirs in a terminal or as a page on a port
install_mailbox() {
cat > /usr/local/bin/mailbox <<'PY'
#!/usr/bin/env python3
"""mailbox: read the lab's Maildir mailboxes (ours, about 90 lines, no packages).

  mailbox USER              list USER's messages, newest first
  mailbox USER N            print message N of that list (1 = newest), headers and body
  mailbox USER --find TEXT [HEADER]
                            print the newest message whose headers contain TEXT (exit 1 if none),
                            or only its HEADER lines, each on one line (Authentication-Results, Received)
  mailbox --serve PORT      the same as a small web page: /USER, /USER/N, /USER?find=TEXT[&header=NAME]

USER is a mailbox on this server (carol on mx2; alice and dmarc-reports on mta1; bounces on news).
"""
import email, email.policy, glob, html, os, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

BASE = "/var/mail/vhosts"


def boxes():
    return sorted(os.path.basename(p) for p in glob.glob(f"{BASE}/*/*"))


def messages(user):
    files = [f for d in glob.glob(f"{BASE}/*/{user}") for sub in ("new", "cur") for f in glob.glob(f"{d}/{sub}/*")]
    return sorted(files, key=os.path.getmtime, reverse=True)


def parse(path):
    with open(path, "rb") as fh:
        return email.message_from_binary_file(fh, policy=email.policy.default)


def summary(user):
    lines = [f"{user}: {len(messages(user))} message(s), newest first"]
    for i, p in enumerate(messages(user), 1):
        m = parse(p)
        lines.append(f"{i:3}  {m.get('Date', '')[:25]:25}  {str(m.get('From', ''))[:30]:30}  {m.get('Subject', '')}")
        for ar in m.get_all("Authentication-Results") or []:
            lines.append("       " + " ".join(str(ar).split()))
    return "\n".join(lines) + "\n"


def show(path):
    with open(path, "rb") as fh:
        return fh.read().decode(errors="replace")


def find(user, text, header=None):
    for p in messages(user):
        m = parse(p)
        if any(text in str(v) for v in m.values()):
            if header:
                return "".join(f"{header}: {' '.join(str(v).split())}\n" for v in m.get_all(header) or [])
            return show(p)
    return None


def answer(user, n=None, text=None, header=None):
    if user not in boxes():
        return 404, f"no mailbox {user!r} here; mailboxes: {', '.join(boxes())}\n"
    if text is not None:
        found = find(user, text, header)
        return (200, found) if found else (404, f"no message for {user} with {text!r}\n")
    if n is not None:
        msgs = messages(user)
        return (200, show(msgs[n - 1])) if 0 < n <= len(msgs) else (404, f"{user} has no message {n}\n")
    return 200, summary(user)


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        u = urlparse(self.path)
        parts = [p for p in u.path.split("/") if p]
        q = parse_qs(u.query)
        if not parts:
            code, body = 200, "\n".join(f"<a href='/{b}'>{b}</a>" for b in boxes())
        else:
            n = int(parts[1]) if len(parts) > 1 and parts[1].isdigit() else None
            header = q.get("header", [None])[0]
            code, body = answer(parts[0], n, q.get("find", [None])[0], header)
            if header:   # plain text, for scripts and checks
                self.send_response(code)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.end_headers()
                self.wfile.write(body.encode())
                return
            body = html.escape(body)
        page = f"<!doctype html><title>lab mailbox</title><pre>{body}</pre>".encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(page)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["--serve"]:
        ThreadingHTTPServer(("0.0.0.0", int(a[1])), Page).serve_forever()
    elif len(a) == 1:
        print(answer(a[0])[1], end="")
    elif len(a) == 2 and a[1].isdigit():
        code, body = answer(a[0], int(a[1])); print(body, end=""); sys.exit(code != 200)
    elif len(a) in (3, 4) and a[1] == "--find":
        code, body = answer(a[0], text=a[2], header=a[3] if len(a) == 4 else None)
        print(body, end=""); sys.exit(code != 200)
    else:
        print(__doc__); sys.exit(2)
PY
chmod 755 /usr/local/bin/mailbox
}
# ---- this server ----
net 10.0.0.25/24
postfix_base mta1.pyite.lab pyite.lab
# relay for pyite.lab's own users (alice's computer) and for this host, for nobody else
postconf -e 'mynetworks = 127.0.0.0/8 10.0.0.10/32' \
  'smtpd_relay_restrictions = permit_mynetworks, reject_unauth_destination' \
  'smtp_tls_security_level = may' 'local_header_rewrite_clients = permit_mynetworks'
mailboxes pyite.lab alice dmarc-reports postmaster
# the TSIG key that lets mta1 publish its own DKIM keys on ns1 (TXT under _domainkey.pyite.lab only)
cat > /root/dkim-update.key <<'KEY'
key "mta1-dkim" { algorithm hmac-sha256; secret "Xt7az5lOH5Dpk7u9GrGix54bzGZEU4s9epGdsiFYQQQ="; };
KEY
chmod 600 /root/dkim-update.key
rspamd_base "127.0.0.0/8, 10.0.0.10/32"
# DKIM signing (made by the server template): a 2048-bit RSA key, readable by rspamd only
mkdir -p /var/lib/rspamd/dkim
rspamadm dkim_keygen -d pyite.lab -s s2027 -b 2048 -k /var/lib/rspamd/dkim/pyite.lab.s2027.key > /root/dkim-s2027.txt
chown -R rspamd:rspamd /var/lib/rspamd/dkim
chmod 600 /var/lib/rspamd/dkim/pyite.lab.s2027.key
cat > /etc/rspamd/local.d/dkim_signing.conf <<'CONF'
domain {
  pyite.lab {
    selector = "s2027";
    path = "/var/lib/rspamd/dkim/pyite.lab.s2027.key";
  }
}
CONF
# who sends mail as pyite.lab, from the mail team's plan
mkdir -p /root/plan
cat > /root/plan/mail-senders.txt <<'PLAN'
Mail senders for pyite.lab and its subdomains (mail team, kept with the DNS records)

who                  sends as                      from                          status
mta1                 every staff address           mta1.pyite.lab                in use
news                 news@news.pyite.lab           news.pyite.lab                in use: the weekly newsletter
MailCloud (CRM)      sales@pyite.lab               MailCloud's servers           in use
Helpdesk Co          support@pyite.lab             Helpdesk Co's servers         in use

Rules
- Every vendor that sends as pyite.lab is listed in its SPF record by an include of the vendor's own
  SPF record, never by copying its addresses: vendors change their addresses without telling us.
- SPF ends with -all. DMARC for pyite.lab is p=reject since this week (it was p=none for six months
  of reports first), and stays there.
- DKIM private keys are readable by the signer only.
PLAN
install_mailbox
start_rspamd
start_postfix
