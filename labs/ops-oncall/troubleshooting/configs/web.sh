#!/bin/bash
# web1 and web2: the Copperleaf shop, nginx serving the shop's page on / and a health answer on /healthz. web1 sits
# on core1's shop LAN, web2 on core2's; customers reach either one (the shop is up when one answers). The shop's
# access logs go to /var/log/shop, a small filesystem of its own (64 MiB), which the shift fills on web1.
# oncall-node (port 9310 on the ops LAN) gives mon's Prometheus the disk and nginx state, and runs the shift's faults.
n=$(hostname | tr -dc 0-9)                       # web1 -> 1
ip addr add 192.168.0.3$n/24 dev eth1 2>/dev/null   # ops LAN: management only, no route through it
ip link set eth1 mtu 1500 up
if [ "$n" = 1 ]; then a=198.51.100.10; gw=198.51.100.1; else a=198.51.100.74; gw=198.51.100.65; fi
ip addr add $a/26 dev eth2 2>/dev/null
ip link set eth2 up
ip route replace default via $gw dev eth2
ip -6 route del default dev eth0 2>/dev/null
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
mkdir -p /var/www/shop /var/log/shop
mountpoint -q /var/log/shop || mount -t tmpfs -o size=64m tmpfs /var/log/shop
printf '<!doctype html>\n<title>Copperleaf Outfitters</title>\n<h1>Copperleaf Outfitters</h1>\n<p>Served by %s</p>\n' "$(hostname)" > /var/www/shop/index.html
cat > /etc/nginx/sites-enabled/default <<NGX
server {
    listen 80 default_server;
    root /var/www/shop;
    index index.html;
    access_log /var/log/shop/access.log;
    location = /healthz { default_type text/plain; return 200 "ok $(hostname)\n"; }
}
NGX
systemctl enable --now nginx.service 2>/dev/null; systemctl reload nginx.service 2>/dev/null
# oncall-node, the same program on the routers and the web servers (router-init.sh and web.sh carry one copy each)
cat > /usr/local/bin/oncall-node <<'EOF_ONCALL_NODE'
#!/usr/bin/env python3
"""oncall-node: metrics and the shift's faults on one Copperleaf node (ops-oncall; stdlib Python only).

Listens on the node's ops LAN address (eth1), port 9310, management only:

  GET  /metrics          Prometheus text: oncall_link_up{iface} (1 when the interface is up), on routers
                         oncall_bgp_peer_up{peer,description} (1 when the session is Established), on web1/web2
                         oncall_disk_used_ratio{mount="/var/log/shop"} and oncall_nginx_up
  POST /fault/<name>     start one of the fixed faults below in the background; anything else is refused
  GET  /faults           the faults this node knows

Faults (the shift's player on mon calls them; numbers are seconds, whole, checked):
  flap?iface=eth3&times=4&down=15&up=30   take an interface down and up again, `times` times (core routers)
  bgp-blip?peer=100.64.2.0&secs=45         shut a BGP neighbor, then bring it back (edge routers)
  disk-fill?pct=92                         fill the 64 MiB /var/log/shop to about pct % (web servers)
  disk-clean                               remove what disk-fill wrote
  outage?secs=150                          stop nginx, start it again after secs (web servers)
  reset                                    undo every fault on this node now
Each fault started is logged to /var/log/oncall-node.log with the time (UTC).
"""
import http.server
import json
import os
import re
import shutil
import socket
import subprocess
import threading
import time
import urllib.parse

HOST = socket.gethostname()
SHOP = "/var/log/shop"
LOG = "/var/log/oncall-node.log"
IFACE = re.compile(r"eth[0-9]{1,2}")
PEER = re.compile(r"[0-9]{1,3}(\.[0-9]{1,3}){3}")


def log(msg):
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%dT%H:%M:%SZ ", time.gmtime()) + f"{HOST} {msg}\n")


def sh(*cmd, timeout=20):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None


def vtysh(*lines):
    args = ["vtysh"]
    for l in lines:
        args += ["-c", l]
    return sh(*args)


def is_router():
    return shutil.which("vtysh") is not None


def num(q, key, default, lo, hi):
    try:
        v = int(q.get(key, [default])[0])
    except ValueError:
        raise ValueError(f"{key} is a whole number")
    if not lo <= v <= hi:
        raise ValueError(f"{key} must be {lo}..{hi}")
    return v


# ---------------------------------------------------------------- metrics
def metrics():
    out = ["# HELP oncall_link_up 1 when the interface is up (operstate up), else 0.", "# TYPE oncall_link_up gauge"]
    for i in sorted(os.listdir("/sys/class/net")):
        if not IFACE.fullmatch(i) or i in ("eth0", "eth1"):
            continue
        try:
            st = open(f"/sys/class/net/{i}/operstate").read().strip()
        except OSError:
            continue
        out.append(f'oncall_link_up{{iface="{i}"}} {1 if st == "up" else 0}')
    if is_router():
        r = sh("vtysh", "-c", "show bgp ipv4 unicast summary json", timeout=5)
        try:
            peers = json.loads(r.stdout or "{}").get("peers", {}) if r else {}
        except ValueError:
            peers = {}
        out += ["# HELP oncall_bgp_peer_up 1 when the BGP session is Established, else 0.", "# TYPE oncall_bgp_peer_up gauge"]
        for p, d in sorted(peers.items()):
            desc = str(d.get("desc") or d.get("description") or "").replace('"', "")
            out.append(f'oncall_bgp_peer_up{{peer="{p}",description="{desc}"}} {int(d.get("state") == "Established")}')
    if os.path.isdir(SHOP):
        st = os.statvfs(SHOP)
        used = 1 - st.f_bavail / st.f_blocks if st.f_blocks else 0
        out += ["# HELP oncall_disk_used_ratio The share of the filesystem in use, 0 to 1.", "# TYPE oncall_disk_used_ratio gauge",
                f'oncall_disk_used_ratio{{mount="{SHOP}"}} {used:.4f}']
        r = sh("systemctl", "is-active", "-q", "nginx.service", timeout=5)
        out += ["# HELP oncall_nginx_up 1 when nginx is running.", "# TYPE oncall_nginx_up gauge",
                f"oncall_nginx_up {1 if r is not None and r.returncode == 0 else 0}"]
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------- faults
def flap(q):
    iface = q.get("iface", ["eth3"])[0]
    if not IFACE.fullmatch(iface) or iface in ("eth0", "eth1"):
        raise ValueError("iface must be a data interface (eth2 and up)")
    times, down, up = num(q, "times", 4, 1, 20), num(q, "down", 15, 1, 300), num(q, "up", 30, 1, 300)

    def go():
        for k in range(times):
            sh("ip", "link", "set", iface, "down")
            log(f"flap {iface} down ({k + 1}/{times})")
            time.sleep(down)
            sh("ip", "link", "set", iface, "up")
            log(f"flap {iface} up ({k + 1}/{times})")
            if k + 1 < times:
                time.sleep(up)
    return go


def bgp_blip(q):
    peer = q.get("peer", [""])[0]
    if not PEER.fullmatch(peer):
        raise ValueError("peer is an IPv4 address")
    secs = num(q, "secs", 45, 1, 600)
    asn = json.loads((sh("vtysh", "-c", "show bgp summary json").stdout or "{}")).get("ipv4Unicast", {}).get("as")

    def go():
        vtysh("configure terminal", f"router bgp {asn}", f"neighbor {peer} shutdown")
        log(f"bgp-blip neighbor {peer} shutdown")
        time.sleep(secs)
        vtysh("configure terminal", f"router bgp {asn}", f"no neighbor {peer} shutdown")
        log(f"bgp-blip neighbor {peer} back")
    return go


def disk_fill(q):
    pct = num(q, "pct", 92, 1, 99)

    def go():
        st = os.statvfs(SHOP)
        want = int(st.f_blocks * st.f_frsize * pct / 100) - (st.f_blocks - st.f_bavail) * st.f_frsize
        n = 0
        while want > 0:   # in 4 MiB pieces, a few seconds apart: a log that grows, not a file that appears
            size = min(want, 4 << 20)
            with open(f"{SHOP}/access.log.{n}", "wb") as f:
                f.write(b"\0" * size)
            want -= size
            n += 1
            time.sleep(2)
        log(f"disk-fill {SHOP} to {pct} %")
    return go


def disk_clean(q):
    def go():
        for f in os.listdir(SHOP):
            if f.startswith("access.log."):
                os.remove(os.path.join(SHOP, f))
        log(f"disk-clean {SHOP}")
    return go


def outage(q):
    secs = num(q, "secs", 150, 1, 900)

    def go():
        sh("systemctl", "stop", "nginx.service")
        log("outage: nginx stopped")
        time.sleep(secs)
        sh("systemctl", "start", "nginx.service")
        log("outage: nginx started")
    return go


def reset(q):
    def go():
        for i in os.listdir("/sys/class/net"):
            if IFACE.fullmatch(i) and i not in ("eth0", "eth1"):
                sh("ip", "link", "set", i, "up")
        if is_router():
            run = sh("vtysh", "-c", "show running-config").stdout or ""
            asn = re.search(r"^router bgp (\d+)", run, re.M)
            for p in re.findall(r"^ neighbor (\S+) shutdown$", run, re.M):
                vtysh("configure terminal", f"router bgp {asn.group(1)}", f"no neighbor {p} shutdown")
        if os.path.isdir(SHOP):
            disk_clean(q)()
            sh("systemctl", "start", "nginx.service")
        log("reset")
    return go


FAULTS = {"flap": flap, "bgp-blip": bgp_blip, "disk-fill": disk_fill, "disk-clean": disk_clean, "outage": outage,
          "reset": reset}


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body, kind="application/json"):
        data = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path == "/metrics":
            return self.reply(200, metrics(), "text/plain; version=0.0.4")
        if self.path == "/faults":
            return self.reply(200, sorted(FAULTS))
        self.reply(404, {"error": "no such endpoint"})

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        name = u.path.removeprefix("/fault/")
        if not u.path.startswith("/fault/") or name not in FAULTS:
            return self.reply(404, {"error": f"no fault {name!r}; known: {', '.join(sorted(FAULTS))}"})
        try:
            go = FAULTS[name](urllib.parse.parse_qs(u.query))
        except ValueError as e:
            return self.reply(400, {"error": str(e)})
        threading.Thread(target=go, daemon=True).start()
        self.reply(200, {"node": HOST, "fault": name, "ts": round(time.time(), 3)})


if __name__ == "__main__":
    addr = sh("sh", "-c", "ip -4 -o addr show eth1 | awk '{print $4}' | cut -d/ -f1").stdout.strip() or "0.0.0.0"
    http.server.ThreadingHTTPServer((addr, 9310), Handler).serve_forever()
EOF_ONCALL_NODE
chmod 755 /usr/local/bin/oncall-node
systemctl is-active -q oncall-node.service || systemd-run --unit=oncall-node --quiet python3 /usr/local/bin/oncall-node
true
