#!/bin/sh
# s1, s2 (staging) and p1, p2 (prod): the management plane. An address on the management LAN, and netapply, the
# router's small deploy API, which the pipeline's jobs on runner call to check, apply and verify a configuration.
# netapply stands in for the HTTP API a vendor's router offers (RESTCONF, eAPI, NX-API): it accepts a whole FRR
# configuration file and applies only the difference, with FRR's own tools. The address is set in the Linux kernel,
# not in FRR, like a management port the routing configuration never touches.
h=$(hostname)                                    # s1, s2, p1, p2
case $h in s1) n=11 ;; s2) n=12 ;; p1) n=1 ;; p2) n=2 ;; *) n=99 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null

# The deploy token: one per environment, so a leaked staging token can't change prod. The pipeline holds it as a
# Gitea Actions secret, never in the repository. Test values for this lab series only (ctl has them in
# /root/deploy-tokens.txt, where the team lead keeps them).
mkdir -p /etc/netapply /run/netapply
case $h in s*) env=staging; tok=stg-lab-6f1c2e9a ;; *) env=prod; tok=prd-lab-0b7d4a33 ;; esac
[ -f /etc/netapply/token ] || printf '%s\n' "$tok" > /etc/netapply/token
chmod 600 /etc/netapply/token
printf '%s\n' "$env" > /etc/netapply/environment

cat > /usr/local/bin/netapply <<'PY'
#!/usr/bin/env python3
"""netapply: this router's deploy API on port 8080 of its management address (lab series cicd-pipe and cicd-troubleshooting).

  POST /check              body: a whole frr.conf. A dry run (vtysh --dryrun); then frr-reload.py --test, which
                           prints the lines that would be deleted and added. 200 with that diff, 422 if FRR rejects it.
  POST /apply?commit=SHA   the same dry run, then frr-reload.py --reload, which applies only the difference.
  GET  /status             the commit applied last, the BGP sessions and the prefixes in BGP, as JSON.
  GET  /ping?dst=ADDR      three pings from this router's loopback, as JSON.

Every request needs the header "Authorization: Bearer <token>" with the token in /etc/netapply/token. Each request
is logged in /var/log/netapply.log with the address it came from."""
import http.server, json, re, socket, subprocess, time, urllib.parse

HOST = socket.gethostname()
TOKEN = open("/etc/netapply/token").read().strip()
LOG = "/var/log/netapply.log"
CAND = "/run/netapply/candidate.conf"


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def run(*cmd, timeout=60, stdout_only=False):
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    return r.returncode, (r.stdout if stdout_only else r.stdout + r.stderr).strip()


def vtysh_json(cmd):
    rc, out = run("vtysh", "-c", cmd)
    try:
        return json.loads(out)
    except ValueError:
        return {}


def loopback():
    data = vtysh_json("show interface lo json")
    for a in data.get("lo", {}).get("ipAddresses", []):
        if a.get("address", "").startswith("10.255."):
            return a["address"].split("/")[0]
    return None


def dry_run(text):
    with open(CAND, "w") as f:
        f.write(text)
    rc, out = run("vtysh", "--dryrun", "-f", CAND)
    if rc != 0:
        return False, "FRR rejects the configuration (vtysh --dryrun):\n" + out
    rc, out = run("python3", "/usr/lib/frr/frr-reload.py", "--test", CAND, stdout_only=True)
    if rc != 0:
        return False, "frr-reload.py --test failed:\n" + out
    return True, out or "(no change: the router already runs this configuration)"


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body, kind="application/json"):
        data = (json.dumps(body, indent=1) if kind == "application/json" else body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):
        pass

    def allowed(self):
        if self.headers.get("Authorization", "") == "Bearer " + TOKEN:
            return True
        log(f"{self.client_address[0]} {self.command} {self.path.split('?')[0]} -> 401 (no or wrong token)")
        self.reply(401, {"error": "401 Unauthorized: no token, or not this environment's token"})
        return False

    def do_POST(self):
        if not self.allowed():
            return
        url = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(url.query)
        text = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode()
        if url.path not in ("/check", "/apply"):
            return self.reply(404, {"error": "no such endpoint"})
        ok, out = dry_run(text)
        if not ok:
            log(f"{self.client_address[0]} POST {url.path} -> 422 rejected")
            return self.reply(422, out, "text/plain")
        if url.path == "/check":
            log(f"{self.client_address[0]} POST /check -> 200 (dry run passed)")
            return self.reply(200, out, "text/plain")
        commit = re.sub(r"[^0-9a-f]", "", q.get("commit", ["unknown"])[0])[:40] or "unknown"
        rc, out = run("python3", "/usr/lib/frr/frr-reload.py", "--reload", CAND, timeout=120)
        if rc != 0:
            log(f"{self.client_address[0]} POST /apply {commit[:10]} -> 500 frr-reload.py failed")
            return self.reply(500, "frr-reload.py --reload failed:\n" + out, "text/plain")
        with open("/run/netapply/applied", "w") as f:
            f.write(commit + "\n")
        log(f"{self.client_address[0]} POST /apply -> 200 applied commit {commit[:10]}")
        self.reply(200, {"hostname": HOST, "applied": commit})

    def do_GET(self):
        if not self.allowed():
            return
        url = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(url.query)
        if url.path == "/status":
            try:
                applied = open("/run/netapply/applied").read().strip()
            except FileNotFoundError:
                applied = None
            summ = vtysh_json("show bgp ipv4 unicast summary json")
            peers = {a: p.get("state") for a, p in summ.get("peers", {}).items()}
            routes = sorted(vtysh_json("show bgp ipv4 unicast json").get("routes", {}))
            return self.reply(200, {"hostname": HOST, "applied": applied, "peers": peers, "bgp_prefixes": routes})
        if url.path == "/ping":
            dst = q.get("dst", [""])[0]
            if not re.fullmatch(r"[0-9.]{7,15}", dst):
                return self.reply(400, {"error": "dst must be an IPv4 address"})
            src = loopback()
            rc, out = run("ping", "-c", "3", "-W", "1", "-I", src or "lo", dst, timeout=15)
            log(f"{self.client_address[0]} GET /ping {dst} -> {'ok' if rc == 0 else 'no reply'}")
            return self.reply(200, {"hostname": HOST, "src": src, "dst": dst, "ok": rc == 0, "output": out})
        self.reply(404, {"error": "no such endpoint"})


addr = subprocess.run(["sh", "-c", "ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1"],
                      capture_output=True, text=True).stdout.strip() or "0.0.0.0"
log(f"netapply listening on {addr}:8080 ({open('/etc/netapply/environment').read().strip()})")
http.server.ThreadingHTTPServer((addr, 8080), Handler).serve_forever()
PY
chmod 755 /usr/local/bin/netapply
nohup /usr/local/bin/netapply >/dev/null 2>&1 &
