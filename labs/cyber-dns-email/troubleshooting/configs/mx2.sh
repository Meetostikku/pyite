# mx2: partner.lab's inbound mail server and carol's mailbox. rspamd checks every message Postfix
# receives (SPF, DKIM, DMARC), writes its verdict into Authentication-Results, and acts on the sender
# domain's DMARC policy. The page on port 8080 (mailbox, ours) shows carol's mail. mx2 is the partner's:
# read it, but the fixes for pyite.lab's tickets belong on pyite.lab's own servers.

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
net 10.0.0.30/24
postfix_base mx2.partner.lab partner.lab
mailboxes partner.lab carol postmaster
rspamd_base "127.0.0.0/8"
echo "enabled = false;" > /etc/rspamd/local.d/dkim_signing.conf
# act on the sender's DMARC policy: reject for p=reject, a spam header for p=quarantine
cat > /etc/rspamd/local.d/dmarc.conf <<'CONF'
actions {
  quarantine = "add header";
  reject = "reject";
}
CONF
# SPF as RFC 7208 section 4.6.4 says: at most 10 terms that cause DNS lookups (rspamd's own default is
# looser); keep evaluated records no longer than their TTL
cat > /etc/rspamd/local.d/spf.conf <<'CONF'
max_dns_requests = 10;
min_cache_ttl = 5s;
CONF
# the lab's names end in .lab, which is in no public suffix list: mx2's copy of the list adds it, so
# rspamd finds the organisational domain of news.pyite.lab (pyite.lab) as it would under a real TLD
{ cat /usr/share/rspamd/effective_tld_names.dat; printf '\n// the lab (PYITE): names are registered one level below lab.\nlab\n'; } > /etc/rspamd/lab-tld.dat
echo 'url_tld = "/etc/rspamd/lab-tld.dat";' >> /etc/rspamd/local.d/options.inc
install_mailbox
start_rspamd
start_postfix
(setsid mailbox --serve 8080 >/dev/null 2>&1 &)
