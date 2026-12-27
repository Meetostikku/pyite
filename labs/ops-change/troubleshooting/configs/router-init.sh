#!/bin/sh
# edge1, edge2, core1, core2: Copperleaf's routers. Their management plane: an address on the ops LAN (eth1, not in
# OSPF, never routed), OpenSSH on it with the account netops whose login shell is vtysh, and netapply, the router's
# small deploy API the pipeline calls. The address is set in the Linux kernel, not in FRR, like a management port the
# routing configuration never touches: a bad deploy can't cut the pipeline or ctl off.
h=$(hostname)
case $h in edge1) n=1 ;; edge2) n=2 ;; core1) n=3 ;; core2) n=4 ;; *) exit 0 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# the public halves of the two test keys this machine trusts (you on ctl, ci on git)
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you.pub <<'EOF_COPPERLEAF'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKo45n8OjCVLHGXHvs11IShmX1Kbm0hebkeADmadvT0a you@ctl (lab test key)
EOF_COPPERLEAF
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/ci.pub <<'EOF_COPPERLEAF'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINXk4wvb+fsd8aongHN71B1mYNMvFwVtHvzDWZ7Vs1e2 ci@git (lab test key)
EOF_COPPERLEAF
mkdir -p /var/log/frr && chown frr:frr /var/log/frr && chmod 775 /var/log/frr

# netops: key logins only; its login shell is vtysh, so `ssh core2 'show ip ospf neighbor'` runs that one FRR command
# and `ssh core2` alone lands at FRR's prompt (group frrvty may run vtysh). Who may log in: you on ctl, and the
# account ci on git (the pipeline's jobs and the colleagues' bots). Test key pairs for this lab only.
grep -q '^/usr/bin/vtysh$' /etc/shells || echo /usr/bin/vtysh >> /etc/shells
id netops >/dev/null 2>&1 || adduser -D -s /usr/bin/vtysh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null
mkdir -p /home/netops/.ssh
cat /opt/copperleaf/keys/you.pub /opt/copperleaf/keys/ci.pub > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
ListenAddress 192.168.0.$n
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
CONF
/usr/sbin/sshd

# netapply: the deploy API (port 8080 on the ops LAN). The pipeline sends a whole FRR configuration; netapply dry-runs
# it and applies only the difference with FRR's own frr-reload.py. One thing it leaves as it finds it: a drain
# (`max-metric router-lsa administrative` under router ospf, `bgp graceful-shutdown` under router bgp). A drain is
# operational state that the change window owns, not part of the router's design in Git: a deploy in the middle of
# a window must not undrain the router under the engineer's hands.
mkdir -p /etc/netapply /run/netapply
[ -f /etc/netapply/token ] || printf '%s\n' dpl-lab-5c2e81f7 > /etc/netapply/token   # test value, this series only
chmod 600 /etc/netapply/token
cat > /usr/local/bin/netapply <<'PY'
#!/usr/bin/env python3
"""netapply: this router's deploy API on port 8080 of its ops LAN address (Copperleaf, lab module ops-change).

  POST /check              body: a whole frr.conf. vtysh --dryrun, then frr-reload.py --test: 200 with the lines
                           that would be deleted and added, 422 if FRR rejects it.
  POST /apply?commit=SHA   the same dry run, then frr-reload.py --reload, which applies only the difference.
  GET  /status             the commit applied last and when, and whether the router is drained, as JSON.

A drain on the router (max-metric router-lsa administrative with an edge's raised default metric, bgp
graceful-shutdown) is kept: netapply adds the same
lines to the candidate before it compares. Every request needs "Authorization: Bearer <token>" (/etc/netapply/token)
and is logged in /var/log/netapply.log."""
import http.server, json, re, socket, subprocess, time, urllib.parse

HOST = socket.gethostname()
TOKEN = open("/etc/netapply/token").read().strip()
LOG = "/var/log/netapply.log"
CAND = "/run/netapply/candidate.conf"


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%dT%H:%M:%SZ ", time.gmtime()) + msg + "\n")


def run(*cmd, timeout=60, stdout_only=False):
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    return r.returncode, (r.stdout if stdout_only else r.stdout + r.stderr).strip()


def drained():
    rc, out = run("vtysh", "-c", "show running-config")
    return {"ospf_max_metric": bool(re.search(r"^ max-metric router-lsa administrative$", out, re.M)),
            "bgp_graceful_shutdown": bool(re.search(r"^ bgp graceful-shutdown$", out, re.M))}


def keep_drain(text):
    d = drained()
    if d["ospf_max_metric"] and "max-metric router-lsa administrative" not in text:
        text = re.sub(r"^(router ospf\n)", r"\1 max-metric router-lsa administrative\n", text, count=1, flags=re.M)
        # an edge's drain (ops/edge-drain.sh) also offers its default route at a higher metric: keep that line too
        rc, run_conf = run("vtysh", "-c", "show running-config")
        m = re.search(r"^ default-information originate always metric \d+$", run_conf, re.M)
        if m:
            text = re.sub(r"^ default-information originate always$", m.group(0), text, count=1, flags=re.M)
    if d["bgp_graceful_shutdown"] and "bgp graceful-shutdown" not in text:
        text = re.sub(r"^(router bgp \d+\n)", r"\1 bgp graceful-shutdown\n", text, count=1, flags=re.M)
    return text


def dry_run(text):
    with open(CAND, "w") as f:
        f.write(keep_drain(text))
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
        self.reply(401, {"error": "401 Unauthorized: no token, or the wrong one"})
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
            f.write(commit + " " + time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()) + "\n")
        log(f"{self.client_address[0]} POST /apply -> 200 applied commit {commit[:10]}")
        self.reply(200, {"hostname": HOST, "applied": commit})

    def do_GET(self):
        if not self.allowed():
            return
        if urllib.parse.urlparse(self.path).path != "/status":
            return self.reply(404, {"error": "no such endpoint"})
        try:
            commit, at = open("/run/netapply/applied").read().split()
        except (FileNotFoundError, ValueError):
            commit, at = None, None
        self.reply(200, {"hostname": HOST, "applied": commit, "applied_at": at, "drained": drained()})


addr = subprocess.run(["sh", "-c", "ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1"],
                      capture_output=True, text=True).stdout.strip() or "0.0.0.0"
log(f"netapply listening on {addr}:8080")
http.server.ThreadingHTTPServer((addr, 8080), Handler).serve_forever()
PY
chmod 755 /usr/local/bin/netapply
nohup /usr/local/bin/netapply >/dev/null 2>&1 &

true
