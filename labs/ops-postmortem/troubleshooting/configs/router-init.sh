#!/bin/sh
# edge1, edge2, core1, core2: the management plane. An address on the ops LAN (eth1, never routed) and netapply,
# the router's small deploy API that ctl's deploy tool calls (copied from the cicd-pipe series and cut down).
# netapply logs every request to /var/log/netapply.log and, as syslog, to mon (192.168.0.12, UDP 514), where Loki
# keeps it. The routers' clocks run on the shop's local time (US Central, TZ below), and their syslog lines carry
# that local time with no zone, as RFC 3164 syslog does: one of the sources pm-review-timeline converts to UTC.
h=$(hostname)
case $h in edge1) n=1 ;; edge2) n=2 ;; core1) n=3 ;; core2) n=4 ;; *) n=99 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# edge2's circuit to isp2 was ordered with a 1500-byte MTU (isp2's side has been 1400 since its tunnel move: isp-init.sh)
[ "$h" = edge2 ] && ip link set eth2 mtu 1500

# A POSIX TZ string (US Central: UTC-6, daylight time UTC-5 from the 2nd Sunday of March to the 1st Sunday of
# November): musl reads it without a time zone database, which this image doesn't have.
echo 'CST6CDT,M3.2.0,M11.1.0' > /etc/TZ
mkdir -p /etc/netapply /run/netapply
[ -f /etc/netapply/token ] || printf '%s\n' copperleaf-deploy-lab-5e2a > /etc/netapply/token   # lab-only test value
chmod 600 /etc/netapply/token

cat > /usr/local/bin/netapply <<'PY'
#!/usr/bin/env python3
"""netapply: this router's deploy API on port 8080 of its ops LAN address (Copperleaf, ops-postmortem).

  POST /apply?commit=SHA   body: a whole frr.conf. A dry run (vtysh --dryrun), then frr-reload.py --reload, which
                           applies only the difference. 200 with the lines added and removed, 422 if FRR rejects it.
  GET  /status             the commit applied last, as JSON.
  GET  /config             the configuration the router started with (/etc/pyite/start.conf), as text.

Every request needs "Authorization: Bearer <token>" (/etc/netapply/token). Each one is logged in
/var/log/netapply.log and sent as syslog (RFC 3164, local time, no zone) to mon."""
import http.server, json, os, re, socket, subprocess, time, urllib.parse

os.environ["TZ"] = open("/etc/TZ").read().strip()
time.tzset()
HOST = socket.gethostname()
TOKEN = open("/etc/netapply/token").read().strip()
CAND = "/run/netapply/candidate.conf"
SYSLOG = ("192.168.0.12", 514)
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def log(msg):
    now = time.time()
    with open("/var/log/netapply.log", "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ", time.localtime(now)) + msg + "\n")
    # <PRI> is facility local0 (16) * 8 + severity notice (5) = 133; the timestamp is RFC 3164's "Mmm dd hh:mm:ss"
    stamp = time.strftime("%b %e %H:%M:%S", time.localtime(now))
    try:
        sock.sendto(f"<133>{stamp} {HOST} netapply: {msg}".encode(), SYSLOG)
    except OSError:
        pass


def run(*cmd, timeout=120):
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body, indent=1).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):
        pass

    def allowed(self):
        if self.headers.get("Authorization", "") == "Bearer " + TOKEN:
            return True
        self.reply(401, {"error": "no token, or a wrong one"})
        return False

    def do_POST(self):
        if not self.allowed():
            return
        url = urllib.parse.urlparse(self.path)
        if url.path != "/apply":
            return self.reply(404, {"error": "no such endpoint"})
        commit = re.sub(r"[^0-9a-f]", "", urllib.parse.parse_qs(url.query).get("commit", [""])[0])[:40] or "unknown"
        with open(CAND, "w") as f:
            f.write(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())
        rc, out, err = run("vtysh", "--dryrun", "-f", CAND)
        if rc != 0:
            log(f"apply {commit[:10]} rejected: FRR refuses the configuration")
            return self.reply(422, {"error": out + err})
        rc, diff, err = run("python3", "/usr/lib/frr/frr-reload.py", "--test", CAND)
        changes = [l.strip() for l in diff.splitlines() if l.strip().startswith(("+", "-")) or l.startswith(("ip ", "no ip "))]
        rc, out, err = run("python3", "/usr/lib/frr/frr-reload.py", "--reload", CAND)
        if rc != 0:
            log(f"apply {commit[:10]} failed: frr-reload.py --reload")
            return self.reply(500, {"error": out + err})
        open("/run/netapply/applied", "w").write(commit + "\n")
        log(f"applied commit {commit[:10]} from {self.client_address[0]}")
        for c in changes[:20]:
            log(f"commit {commit[:10]} changed: {c}")
        self.reply(200, {"hostname": HOST, "applied": commit, "changes": changes})

    def do_GET(self):
        if not self.allowed():
            return
        if self.path.startswith("/config"):
            data = open("/etc/pyite/start.conf", "rb").read()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            return self.wfile.write(data)
        try:
            applied = open("/run/netapply/applied").read().strip()
        except FileNotFoundError:
            applied = None
        self.reply(200, {"hostname": HOST, "applied": applied})


addr = subprocess.run(["sh", "-c", "ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1"],
                      capture_output=True, text=True).stdout.strip() or "0.0.0.0"
log(f"netapply listening on {addr}:8080")
http.server.ThreadingHTTPServer((addr, 8080), Handler).serve_forever()
PY
chmod 755 /usr/local/bin/netapply
pgrep -f /usr/local/bin/netapply >/dev/null || nohup /usr/local/bin/netapply >/dev/null 2>&1 &
