# mx2: partner.lab's inbound mail server and carol's mailbox. rspamd checks every message Postfix
# receives (SPF, DKIM, DMARC) and writes its verdict into Authentication-Results. mx2 offers STARTTLS
# with a certificate made at boot. The page on port 8080 (mailbox, ours) shows carol's mail.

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
# mailbox (ours): read the Maildirs in a terminal or as a page on port 8080
cat > /usr/local/bin/mailbox <<'PY'
#!/usr/bin/env python3
"""mailbox: read the lab's Maildir mailboxes (ours, about 90 lines, no packages).

  mailbox USER              list USER's messages, newest first
  mailbox USER N            print message N of that list (1 = newest), headers and body
  mailbox USER --find TEXT [HEADER]
                            print the newest message whose headers contain TEXT (exit 1 if none),
                            or only its HEADER lines, each on one line (Authentication-Results, Received)
  mailbox --serve PORT      the same as a small web page: /USER, /USER/N, /USER?find=TEXT[&header=NAME]

USER is a mailbox on this server (carol on mx2; alice and dmarc-reports on mx1).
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
# ---- this server ----
ip link set eth1 mtu 1500
ip addr add 192.168.6.10/24 dev eth1
ip route add default via 192.168.6.1
printf 'nameserver 192.168.2.10\n' > /etc/resolv.conf
postfix_base mx2.partner.lab partner.lab
printf 'carol@partner.lab        partner.lab/carol/\npostmaster@partner.lab   partner.lab/carol/\n' > /etc/postfix/vmailbox
postconf -e 'virtual_mailbox_domains = partner.lab' 'virtual_mailbox_maps = texthash:/etc/postfix/vmailbox'
mkdir -p /var/mail/vhosts/partner.lab/carol/new
chown -R 5000:5000 /var/mail/vhosts
# a key and a self-signed certificate for STARTTLS (made fresh on every start of the lab)
mkdir -p /etc/postfix/tls
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 -subj /CN=mx2.partner.lab \
  -addext subjectAltName=DNS:mx2.partner.lab -keyout /etc/postfix/tls/mx2.key -out /etc/postfix/tls/mx2.crt 2>/dev/null
chmod 600 /etc/postfix/tls/mx2.key
postconf -e 'smtpd_tls_cert_file = /etc/postfix/tls/mx2.crt' 'smtpd_tls_key_file = /etc/postfix/tls/mx2.key' \
  'smtpd_tls_security_level = may' 'smtp_tls_security_level = may'
# the TSIG key that lets mx2 publish the TLSA record of its own SMTP port on ns1 (and nothing else)
cat > /root/tlsa-update.key <<'KEY'
key "mx2-tlsa" { algorithm hmac-sha256; secret "SiAwpwDZiiuaR2xHaL7wvtc7CtZeNwiNrp0hHorCt9s="; };
KEY
chmod 600 /root/tlsa-update.key
rspamd_base "127.0.0.0/8"
# mx2 signs nothing of its own (its reports are mail it sends itself)
echo "enabled = false;" > /etc/rspamd/local.d/dkim_signing.conf
# pyite-dmarc-report (ours): DMARC aggregate reports from rspamd's log (rspamd keeps its own in Redis)
cat > /usr/local/bin/pyite-dmarc-report <<'PY'
#!/usr/bin/env python3
"""pyite-dmarc-report (ours, not part of rspamd): mx2's DMARC aggregate reports.

rspamd 3.8 keeps the data for DMARC reports in Redis, and this lab has no Redis. So this script reads
what rspamd logged for each message since the last report (/var/log/rspamd/rspamd.log, one "scan" line
a message) and writes, for every domain whose DMARC record asks for reports (rua=mailto:...), an
aggregate report in the XML format of RFC 9990, then mails it there. A real receiver sends one report a
day per domain, gzipped as an attachment; this one sends when you run it, as plain XML.

  pyite-dmarc-report            write and send the reports
  pyite-dmarc-report --dry-run  only print them
"""
import collections, os, re, subprocess, sys, time, uuid

LOG = "/var/log/rspamd/rspamd.log"
STATE = "/var/lib/pyite-dmarc/offset"
ME = "mx2.partner.lab"
LINE = re.compile(r"scan qid=(\S*) ip=(\S*) envelope_from=(\S*) header_from=(\S*) action=(.*?) symbols=\[(.*)\]")
SYM = re.compile(r"([A-Z0-9_]+)\{([^}]*)\}")


def org(d):   # the organizational domain, good enough for this lab's names: the last two labels
    return ".".join(d.lower().rstrip(".").split(".")[-2:])


def domain(addr):
    return addr.rsplit("@", 1)[-1].lower() if "@" in addr else ""


def dmarc_record(d):
    out = subprocess.run(["dig", "+short", "+time=2", "+tries=1", "TXT", f"_dmarc.{d}"], capture_output=True, text=True).stdout
    txt = "".join(out.replace('" "', "").replace('"', "").split("\n")).strip()
    if not txt.startswith("v=DMARC1"):
        return None
    return {k.strip(): v.strip() for k, v in (t.split("=", 1) for t in txt.split(";") if "=" in t)}


def scans(start):
    with open(LOG, errors="replace") as fh:
        fh.seek(start)
        for line in fh:
            m = LINE.search(line)
            if m:
                yield m.groups()
        end = fh.tell()
    scans.end = end


def main(dry):
    start = int(open(STATE).read()) if os.path.exists(STATE) and not dry else 0
    if os.path.getsize(LOG) < start:
        start = 0
    rows = collections.Counter()
    for qid, ip, env, hdr, action, syms in scans(start):
        s = dict(SYM.findall(syms))
        # the From domain, as rspamd's DMARC symbol names it ("pyite.lab : SPF not aligned ...;reject;");
        # DMARC_NA means the domain had no DMARC record when the message came, so no report covers it
        policy = next((v.split(";")[0].split(" : ")[0].strip() for k, v in s.items()
                       if k.startswith("DMARC_") and k != "DMARC_NA" and v.split(";")[0].strip()), "")
        if not policy:
            continue
        hdom, edom = domain(hdr), domain(env)
        dkim_doms = [d.split(":")[0] for d in s.get("R_DKIM_ALLOW", "").split(";") if d]
        dkim_res = "pass" if dkim_doms else ("fail" if "R_DKIM_REJECT" in s else ("temperror" if "R_DKIM_TEMPFAIL" in s else "none"))
        sigs = [d for d in (s.get("R_DKIM_ALLOW", "") or s.get("R_DKIM_REJECT", "")).split(";") if d]
        dkim_dom, _, sel = (sigs[0] if sigs else "").partition(":s=")
        spf_res = next((r for k, r in (("R_SPF_ALLOW", "pass"), ("R_SPF_FAIL", "fail"), ("R_SPF_SOFTFAIL", "softfail"),
                                      ("R_SPF_NEUTRAL", "neutral"), ("R_SPF_PERMFAIL", "permerror"), ("R_SPF_DNSFAIL", "temperror")) if k in s), "none")
        dkim_aligned = "pass" if any(org(d) == org(hdom) for d in dkim_doms) else "fail"
        spf_aligned = "pass" if spf_res == "pass" and org(edom) == org(hdom) else "fail"
        if action == "reject":
            disp = "reject"
        elif "DMARC_POLICY_QUARANTINE" in s and action != "no action":
            disp = "quarantine"
        else:
            disp = "none"
        rows[(policy, ip, disp, dkim_aligned, spf_aligned, hdom, edom, dkim_dom, sel, dkim_res, spf_res)] += 1
    now = int(time.time())
    by_domain = collections.defaultdict(list)
    for key, n in rows.items():
        by_domain[key[0]].append((key, n))
    for d, recs in sorted(by_domain.items()):
        rec = dmarc_record(d)
        if not rec or "rua" not in rec:
            print(f"{d}: no DMARC record asking for aggregate reports (rua=); nothing to send")
            continue
        rid = f"{uuid.uuid4().hex[:16]}@{ME}"
        xml = [f'<feedback xmlns="urn:ietf:params:xml:ns:dmarc-2.0">', "  <version>1.0</version>",
               "  <report_metadata>", f"    <org_name>{ME}</org_name>", f"    <email>dmarc-noreply@partner.lab</email>",
               f"    <report_id>{rid}</report_id>", f"    <date_range><begin>{now - 86400}</begin><end>{now}</end></date_range>",
               "    <generator>pyite-dmarc-report (lab script)</generator>", "  </report_metadata>",
               "  <policy_published>", f"    <domain>{d}</domain>", f"    <p>{rec.get('p', 'none')}</p>",
               f"    <sp>{rec.get('sp', rec.get('p', 'none'))}</sp>", "  </policy_published>"]
        for (pol, ip, disp, da, sa, hdom, edom, ddom, sel, dres, sres), n in recs:
            xml += ["  <record>", "    <row>", f"      <source_ip>{ip}</source_ip>", f"      <count>{n}</count>",
                    f"      <policy_evaluated><disposition>{disp}</disposition><dkim>{da}</dkim><spf>{sa}</spf></policy_evaluated>",
                    "    </row>", f"    <identifiers><envelope_from>{edom}</envelope_from><header_from>{hdom}</header_from></identifiers>",
                    "    <auth_results>"]
            if ddom:
                xml.append(f"      <dkim><domain>{ddom}</domain><selector>{sel}</selector><result>{dres}</result></dkim>")
            xml += [f"      <spf><domain>{edom}</domain><result>{sres}</result></spf>", "    </auth_results>", "  </record>"]
        xml.append("</feedback>")
        body = "\n".join(xml) + "\n"
        targets = [u.strip()[7:] for u in rec["rua"].split(",") if u.strip().startswith("mailto:")]
        print(f"{d}: {sum(n for _, n in recs)} message(s) in {len(recs)} row(s), to {', '.join(targets)}")
        if dry:
            print(body)
            continue
        msg = (f"From: dmarc-noreply@partner.lab\nTo: {', '.join(targets)}\nSubject: Report Domain: {d} Submitter: {ME} "
               f"Report-ID: <{rid}>\nContent-Type: text/xml\n\n{body}")
        subprocess.run(["/usr/sbin/sendmail", "-i", "-f", "dmarc-noreply@partner.lab", *targets], input=msg, text=True, check=True)
    if not dry:
        os.makedirs(os.path.dirname(STATE), exist_ok=True)
        open(STATE, "w").write(str(getattr(scans, "end", start)))


if __name__ == "__main__":
    main("--dry-run" in sys.argv[1:])
PY
chmod 755 /usr/local/bin/pyite-dmarc-report
start_rspamd
start_postfix
(setsid mailbox --serve 8080 >/dev/null 2>&1 &)
