# collector: the telemetry LAN's end of each router: eth1 to srl1, eth2 to srl2, eth3 to r1.
# Already running at deploy: Prometheus (scrapes nothing yet: each lab adds a file to /etc/prometheus/scrape.d),
# Grafana (Prometheus as its data source) and a small web hook that stands in for a pager.
# gnmic, Alertmanager and snmp_exporter are in the image; the tasks start them.
ip addr add 172.16.1.10/24 dev eth1 2>/dev/null
ip addr add 172.16.2.10/24 dev eth2 2>/dev/null
ip addr add 172.16.3.10/24 dev eth3 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip -6 route del default dev eth0 2>/dev/null || true
mkdir -p /etc/gnmic /etc/prometheus/scrape.d /etc/prometheus/rules.d /var/lib/prometheus /etc/alertmanager \
  /var/lib/alertmanager /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards \
  /var/lib/grafana/dashboards /var/log/grafana

# prom QUERY: ask the local Prometheus and print the answer as "labels value" lines
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r '.data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])"'
SH
# prom-reload: Prometheus reads its configuration and every file in scrape.d and rules.d again
cat > /usr/local/bin/prom-reload <<'SH'
#!/bin/sh
curl -s -X POST http://127.0.0.1:9090/-/reload && echo "Prometheus reloaded" || echo "reload failed: tail /var/log/prometheus.log"
SH
# gnmic-ctl start|stop|restart NAME: one long-running gnmic collector per file, /etc/gnmic/NAME.yaml,
# logging to /var/log/gnmic-NAME.log
cat > /usr/local/bin/gnmic-ctl <<'SH'
#!/bin/sh
a=$1; n=$2
[ -n "$n" ] || { echo "usage: gnmic-ctl start|stop|restart NAME (for /etc/gnmic/NAME.yaml)" >&2; exit 2; }
stop() { pkill -f "gnmic --config /etc/gnmic/$n.yaml" ; while pgrep -f "gnmic --config /etc/gnmic/$n.yaml" >/dev/null; do sleep 0.2; done; }
start() {
  [ -f /etc/gnmic/$n.yaml ] || { echo "no /etc/gnmic/$n.yaml" >&2; exit 1; }
  nohup gnmic --config /etc/gnmic/$n.yaml subscribe --log >/var/log/gnmic-$n.log 2>&1 &
  sleep 2
  if pgrep -f "gnmic --config /etc/gnmic/$n.yaml" >/dev/null; then echo "gnmic $n running"; else echo "gnmic $n stopped: tail /var/log/gnmic-$n.log"; fi
  grep -m3 -E 'level=ERROR' /var/log/gnmic-$n.log
}
case "$a" in
  start) stop; start ;;
  stop) stop; echo "gnmic $n stopped" ;;
  restart) stop; start ;;
  *) echo "usage: gnmic-ctl start|stop|restart NAME" >&2; exit 2 ;;
esac
true
SH
# svc start|restart alertmanager|snmp_exporter: the collector's other programs, each with its file in /etc
cat > /usr/local/bin/svc <<'SH'
#!/bin/sh
case "$2" in
  alertmanager) p=alertmanager; cmd="alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093 --cluster.listen-address=" ;;
  snmp_exporter) p=snmp_exporter; cmd="snmp_exporter --config.file=/etc/prometheus/snmp.yml --config.file=/etc/prometheus/snmp-lab.yml --web.listen-address=127.0.0.1:9116" ;;
  *) echo "usage: svc start|restart alertmanager|snmp_exporter" >&2; exit 2 ;;
esac
pkill -x $p; while pgrep -x $p >/dev/null; do sleep 0.2; done
nohup $cmd >/var/log/$p.log 2>&1 &
sleep 2
pgrep -x $p >/dev/null && echo "$p running" || { echo "$p failed to start:"; tail -3 /var/log/$p.log; }
SH
# peaks [MINUTES]: the highest rate each pipeline shows for the srl1–r1 link in the last minutes (default 3),
# from the samples Prometheus stored: SNMP (snmp_exporter, ifHCInOctets of r1's eth1), node_exporter
# (r1's eth1 received bytes) and gNMI (srl1's ethernet-1/2 out-octets from the 'fast' collector)
cat > /usr/local/bin/peaks <<'PY'
#!/usr/bin/env python3
import json, sys, urllib.parse, urllib.request
m = int(sys.argv[1]) if len(sys.argv) > 1 else 3
def q(e):
    u = "http://127.0.0.1:9090/api/v1/query?" + urllib.parse.urlencode({"query": e})
    return json.load(urllib.request.urlopen(u))["data"]["result"]
out = {}
for key, name, e in [("snmp", "SNMP (snmp_exporter)", 'ifHCInOctets{ifName="eth1"}'),
                     ("node", "node_exporter on r1", 'node_network_receive_bytes_total{job="r1-node",device="eth1"}'),
                     ("gnmi", "gNMI from srl1", 'gnmic_out_octets{job="gnmic-fast",interface_name="ethernet-1/2"}')]:
    r = q("%s[%dm]" % (e, m))
    if not r:
        print("%-22s no samples" % name); continue
    v = [(float(t), float(x)) for t, x in r[0]["values"]]
    v = [v[0]] + [b for a, b in zip(v, v[1:]) if b[1] != a[1]]   # a value repeated by a faster scrape is not new
    if len(v) < 2:
        print("%-22s one value only" % name); continue
    rates = [((b[1] - a[1]) * 8 / (b[0] - a[0]) / 1e6, b[0] - a[0]) for a, b in zip(v, v[1:])]
    pk, gap = max(rates)
    out[key] = round(pk, 1)
    print("%-22s %3d values, peak %6.1f Mbit/s over %4.1f s" % (name, len(v), pk, gap))
print(json.dumps(out))
PY
# the pager: a web hook on 127.0.0.1:5001 that writes each notification Alertmanager sends as one line,
# with the time it arrived. pages prints them.
cat > /usr/local/bin/pager-hook <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        b = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open("/var/log/pages.log", "a") as f:
            for a in b.get("alerts", []):
                l = a["labels"]
                f.write("%.3f %s %s %s\n" % (time.time(), a.get("status"), l.get("alertname"),
                        " ".join("%s=%s" % (k, v) for k, v in sorted(l.items()) if k != "alertname")))
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 5001), H).serve_forever()
PY
cat > /usr/local/bin/pages <<'PY'
#!/usr/bin/env python3
"""pages: every notification the pager received, oldest first, with its time of day (UTC, to the millisecond)"""
import time
lines = [l for l in open("/var/log/pages.log").read().split("\n") if l.strip()]
if not lines:
    print("no pages yet")
for l in lines:
    t, rest = l.split(" ", 1)
    t = float(t)
    print(time.strftime("%H:%M:%S", time.gmtime(t)) + ".%03d" % int((t % 1) * 1000), rest)
PY
chmod +x /usr/local/bin/prom /usr/local/bin/prom-reload /usr/local/bin/gnmic-ctl /usr/local/bin/svc \
  /usr/local/bin/peaks /usr/local/bin/pager-hook /usr/local/bin/pages
touch /var/log/pages.log
pgrep -f pager-hook >/dev/null || nohup /usr/local/bin/pager-hook >/var/log/pager-hook.log 2>&1 &

# snmp_exporter's credentials for r1: the community, as an "auth" the scrape names (the modules come with it)
cat > /etc/prometheus/snmp-lab.yml <<'YML'
auths:
  lab_ro:
    community: lab-ro
    version: 2
YML

# Prometheus: every file in scrape.d is a list of scrape jobs, every file in rules.d a list of rule groups
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 15s
  evaluation_interval: 15s
scrape_config_files: ["/etc/prometheus/scrape.d/*.yml"]
rule_files: ["/etc/prometheus/rules.d/*.yml"]
alerting:
  alertmanagers:
    - static_configs: [{targets: ["127.0.0.1:9093"]}]
YML
pgrep -x prometheus >/dev/null || nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=127.0.0.1:9090 --web.enable-lifecycle \
  >/var/log/prometheus.log 2>&1 &

# Grafana, with Prometheus as its data source; it loads every dashboard file in /var/lib/grafana/dashboards
cat > /etc/grafana/grafana.ini <<'INI'
; Grafana on collector. The admin password is a lab-only test credential. Nothing is sent to Grafana Labs.
[server]
http_addr = 127.0.0.1
http_port = 3000
[paths]
data = /var/lib/grafana
logs = /var/log/grafana
provisioning = /etc/grafana/provisioning
[security]
admin_user = admin
admin_password = pyite-lab
[analytics]
reporting_enabled = false
check_for_updates = false
check_for_plugin_updates = false
[news]
news_feed_enabled = false
INI
cat > /etc/grafana/provisioning/datasources/prometheus.yaml <<'YML'
apiVersion: 1
datasources:
  - {name: Prometheus, uid: prometheus, type: prometheus, access: proxy, url: "http://127.0.0.1:9090", isDefault: true}
YML
cat > /etc/grafana/provisioning/dashboards/lab.yaml <<'YML'
apiVersion: 1
providers:
  - {name: lab, folder: Lab, type: file, updateIntervalSeconds: 10, options: {path: /var/lib/grafana/dashboards}}
YML
pgrep -x grafana >/dev/null || nohup grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini \
  >/var/log/grafana/stdout.log 2>&1 &
true
