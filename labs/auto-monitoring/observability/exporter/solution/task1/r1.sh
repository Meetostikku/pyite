# Task 1: a small exporter on r1 that turns FRR's JSON into Prometheus metrics on 10.255.0.1:9500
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
pkill -f "python3 /usr/local/bin/frr_metrics"
sleep 1
nohup /usr/local/bin/frr_metrics.py >/var/log/frr_metrics.log 2>&1 &
sleep 3
