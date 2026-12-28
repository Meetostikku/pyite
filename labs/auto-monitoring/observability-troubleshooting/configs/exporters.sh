# Every router's exporters, started once when the lab starts: node_exporter (Linux interface counters and the
# textfile collector), plus r1's FRR exporter and r2's OSPF textfile loop from auto-observability-exporter.
# interface settings, run once at deploy (labctl removes this script from the node afterwards, #1854)
case "$(hostname)" in
r1) ip link set eth1 mtu 1500; ip link set eth2 mtu 1500; ip link set eth3 mtu 1500 ;;
r2) ip link set eth1 mtu 1500; ip link set eth2 mtu 1500 ;;
r3) ip link set eth1 mtu 1500; ip link set eth2 mtu 1500 ;;
esac
ip route del default dev eth0 2>/dev/null
mkdir -p /var/lib/node_exporter/textfile /etc/default
# wait until zebra has put the loopback address on lo, or node_exporter can't bind to it
for i in $(seq 30); do
  lo=$(ip -4 -o addr show dev lo | awk '$4 ~ /^10\.255\./ {sub("/32", "", $4); print $4}')
  [ -n "$lo" ] && break; sleep 1
done
# node_exporter's settings live in /etc/default/node_exporter; `exporterctl restart` applies a change
printf '# node_exporter settings\nLISTEN=%s:9100\n' "$lo" > /etc/default/node_exporter
if [ "$(hostname)" = r3 ]; then
  # Dec 18, hardening pass on r3 (change CHG-2291)
  printf '# node_exporter settings\nLISTEN=127.0.0.1:9100\n' > /etc/default/node_exporter
fi
cat > /usr/local/bin/exporterctl <<'SH'
#!/bin/sh
# exporterctl restart|status: (re)start node_exporter with the settings in /etc/default/node_exporter
. /etc/default/node_exporter
case "$1" in
  status) pgrep -a node_exporter || echo "node_exporter is not running"; exit 0 ;;
  restart) pkill -x node_exporter; for i in $(seq 50); do pgrep -x node_exporter >/dev/null || break; sleep 0.2; done ;;
  *) echo "usage: exporterctl restart|status" >&2; exit 2 ;;
esac
nohup node_exporter --web.listen-address="$LISTEN" --collector.disable-defaults \
  --collector.netdev --collector.netclass --collector.textfile \
  --collector.textfile.directory=/var/lib/node_exporter/textfile \
  --collector.netdev.device-exclude='^(lo|eth0)$' --collector.netclass.ignored-devices='^(lo|eth0)$' \
  >/var/log/node_exporter.log 2>&1 &
sleep 1; pgrep -a node_exporter
SH
chmod +x /usr/local/bin/exporterctl
exporterctl restart >/dev/null

case "$(hostname)" in
r1)
cat > /usr/local/bin/frr_metrics.py <<'PY'
#!/usr/bin/env python3
"""frr_metrics: publish FRR's BGP and OSPF state as Prometheus metrics."""
import json, subprocess, time
from http.server import BaseHTTPRequestHandler, HTTPServer

def vtysh(cmd):
    out = subprocess.run(["vtysh", "-c", cmd], capture_output=True, text=True, timeout=5).stdout
    return json.loads(out or "{}")

def collect():
    start = time.monotonic()
    lines = []
    def metric(name, kind, about, samples):
        lines.append(f"# HELP {name} {about}")
        lines.append(f"# TYPE {name} {kind}")
        for labels, value in samples:
            lbl = ",".join(f'{k}="{v}"' for k, v in labels.items())
            lines.append(f"{name}{{{lbl}}} {value}" if lbl else f"{name} {value}")
    peers = vtysh("show bgp ipv4 unicast summary json").get("peers", {})
    metric("frr_bgp_peer_up", "gauge", "1 if the BGP session is Established, else 0.",
           [({"peer": p, "peer_as": d.get("remoteAs")}, int(d.get("state") == "Established"))
            for p, d in peers.items()])
    metric("frr_bgp_peer_prefixes_received", "gauge", "Prefixes accepted from the peer.",
           [({"peer": p}, d.get("pfxRcd", 0)) for p, d in peers.items()])
    metric("frr_bgp_peer_drops_total", "counter", "Times an Established session to the peer went down.",
           [({"peer": p}, d.get("connectionsDropped", 0)) for p, d in peers.items()])
    nbrs = vtysh("show ip ospf neighbor json").get("neighbors", {})
    metric("frr_ospf_neighbor_full", "gauge", "1 if the OSPF neighbor is Full, else 0.",
           [({"neighbor": rid, "interface": n["ifaceName"].split(":")[0]}, int(n["converged"] == "Full"))
            for rid, ns in nbrs.items() for n in ns])
    metric("frr_metrics_collect_seconds", "gauge", "Time spent asking FRR during this scrape.",
           [({}, round(time.monotonic() - start, 4))])
    return "\n".join(lines) + "\n"

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            self.send_error(404)
            return
        body = collect().encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *args):
        pass

HTTPServer(("10.255.0.1", 9500), Handler).serve_forever()
PY
chmod +x /usr/local/bin/frr_metrics.py
nohup /usr/local/bin/frr_metrics.py >/var/log/frr_metrics.log 2>&1 &
;;
r2)
cat > /usr/local/bin/ospf-textfile.sh <<'SH'
#!/bin/sh
# Every 15 s, count r2's Full OSPF neighbors and write the number where node_exporter reads it.
dir=/var/lib/node_exporter/textfile
while true; do
  n=$(vtysh -c 'show ip ospf neighbor json' | jq '[.neighbors[][] | select(.converged == "Full")] | length')
  printf '# HELP frr_ospf_neighbors_full OSPF neighbors in state Full.\n# TYPE frr_ospf_neighbors_full gauge\nfrr_ospf_neighbors_full %s\n' "$n" >"$dir/frr_ospf.prom.tmp"
  mv "$dir/frr_ospf.prom.tmp" "$dir/frr_ospf.prom"
  sleep 15
done
SH
chmod +x /usr/local/bin/ospf-textfile.sh
nohup /usr/local/bin/ospf-textfile.sh >/dev/null 2>&1 &
;;
esac
