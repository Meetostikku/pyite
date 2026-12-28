# collector: the telemetry collector on r3's LAN, 192.168.100.10. Prometheus 2.52 (:9090) stores what it
# scrapes; Grafana 11.0 (:3000) draws it; Alertmanager 0.27 (:9093) routes alerts
# to the pager, a stand-in for a paging service. Every router is reached on its loopback, through r3.
ip addr add 192.168.100.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
ip route replace 10.0.0.0/8 via 192.168.100.1
ip route replace 192.168.0.0/16 via 192.168.100.1
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/grafana/provisioning/datasources \
  /etc/grafana/provisioning/dashboards /var/lib/grafana/dashboards /var/log/grafana

# The lab's starting Prometheus: tel-pipeline-frr's two jobs every 15 seconds, rule files from
# /etc/prometheus/rules (none yet), and alerts sent to the Alertmanager on this host
[ -f /etc/prometheus/prometheus.yml.lab ] || {
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 15s
  evaluation_interval: 15s
rule_files: ['/etc/prometheus/rules/*.yml']
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['127.0.0.1:9093']
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: node
    static_configs:
      - {targets: ['10.255.0.1:9100'], labels: {router: r1}}
      - {targets: ['10.255.0.2:9100'], labels: {router: r2}}
      - {targets: ['10.255.0.3:9100'], labels: {router: r3}}
  - job_name: frr
    static_configs:
      - {targets: ['10.255.0.1:9342'], labels: {router: r1}}
      - {targets: ['10.255.0.2:9342'], labels: {router: r2}}
      - {targets: ['10.255.0.3:9342'], labels: {router: r3}}
YML
# Alertmanager 0.27: every alert goes to the pager. group_wait and repeat_interval are Alertmanager's
# defaults; group_interval is 10 s instead of 5 minutes, so a new page in a group isn't held back long
mkdir -p /etc/alertmanager /var/lib/alertmanager
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 30s
  group_interval: 10s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: 'http://127.0.0.1:9099/'
        send_resolved: true
YML
touch /etc/prometheus/prometheus.yml.lab; }

# Grafana's settings for this lab: no update checks or reporting (the lab has no Internet).
# The admin password is a lab-only test credential.
cat > /etc/grafana/grafana.ini <<'INI'
[server]
http_addr = 0.0.0.0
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
cat > /etc/grafana/provisioning/datasources/prometheus.yml <<'YML'
apiVersion: 1
datasources:
  - {name: Prometheus, uid: prom, type: prometheus, access: proxy, url: 'http://127.0.0.1:9090', isDefault: true}
YML
cat > /etc/grafana/provisioning/dashboards/files.yml <<'YML'
apiVersion: 1
providers:
  - {name: lab, folder: Lab, type: file, options: {path: /var/lib/grafana/dashboards}}
YML

# prom QUERY: ask the local Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
# reload-prom: check Prometheus's files with promtool, then tell Prometheus to read them again
cat > /usr/local/bin/reload-prom <<'SH'
#!/bin/sh
promtool check config /etc/prometheus/prometheus.yml >/tmp/promtool.out 2>&1 || { cat /tmp/promtool.out; exit 1; }
pkill -HUP -x prometheus && echo "Prometheus reloaded"
SH
chmod +x /usr/local/bin/prom /usr/local/bin/reload-prom

# The lab's Grafana dashboard, "BGP sessions": each session's state as Prometheus has it, and the
# textfile collector's count of session drops on r1
cat > /var/lib/grafana/dashboards/bgp.json <<'JSON'
{"uid": "bgp", "title": "BGP sessions", "schemaVersion": 39, "time": {"from": "now-10m", "to": "now"},
 "refresh": "5s",
 "panels": [
  {"id": 1, "type": "timeseries", "title": "frr_bgp_peer_state (1 Established, 0 Down)",
   "gridPos": {"x": 0, "y": 0, "w": 24, "h": 9}, "datasource": {"type": "prometheus", "uid": "prom"},
   "fieldConfig": {"defaults": {"custom": {"drawStyle": "points", "pointSize": 6}}, "overrides": []},
   "targets": [{"refId": "A", "expr": "frr_bgp_peer_state", "legendFormat": "{{router}} to {{peer}}"}]},
  {"id": 2, "type": "timeseries", "title": "r1: BGP sessions dropped (textfile counter)",
   "gridPos": {"x": 0, "y": 9, "w": 24, "h": 8}, "datasource": {"type": "prometheus", "uid": "prom"},
   "targets": [{"refId": "A", "expr": "bgp_neighbor_connections_dropped_total{router=\"r1\"}", "legendFormat": "r1 to {{peer}}"}]}
 ]}
JSON

# pager: a stand-in for a paging service. It accepts Alertmanager's webhook POSTs on port 9099 and
# appends each alert in them, as one line of JSON with the time it arrived, to /var/log/pager.jsonl;
# a GET returns that file, so the routers' wait-page can watch for a page
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        t = time.time()
        with open("/var/log/pager.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"t": round(t, 3), "received": time.strftime("%H:%M:%S", time.localtime(t)) + ".%03d" % (t % 1 * 1000),
                                    "status": a["status"], "alertname": a["labels"].get("alertname"),
                                    "router": a["labels"].get("router"), "peer": a["labels"].get("peer"),
                                    "startsAt": a.get("startsAt")}) + "\n")
        self.send_response(200); self.end_headers()
    def do_GET(self):
        try: body = open("/var/log/pager.jsonl", "rb").read()
        except FileNotFoundError: body = b""
        self.send_response(200); self.send_header("Content-Type", "application/x-ndjson"); self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a): pass
http.server.HTTPServer(("0.0.0.0", 9099), H).serve_forever()
PY
# pager-log: the pages received so far, one line each
cat > /usr/local/bin/pager-log <<'SH'
#!/bin/sh
[ -s /var/log/pager.jsonl ] || { echo "no pages yet"; exit 0; }
jq -r '"\(.received)  \(.status)  \(.alertname)  router=\(.router) peer=\(.peer)"' /var/log/pager.jsonl
SH
# pages-since EPOCH ALERTNAME: firing pages of that alert received after EPOCH (the Runs tab's probe)
cat > /usr/local/bin/pages-since <<'SH'
#!/bin/sh
[ -f /var/log/pager.jsonl ] || exit 0
jq -r --argjson s "$1" --arg n "$2" 'select(.t > $s and .alertname == $n and .status == "firing") | "firing \(.router) \(.peer)"' /var/log/pager.jsonl
SH
# reload-am: check Alertmanager's file with amtool, then tell it to read it again
cat > /usr/local/bin/reload-am <<'SH'
#!/bin/sh
if command -v amtool >/dev/null; then
  amtool check-config /etc/alertmanager/alertmanager.yml >/tmp/amtool.out 2>&1 || { cat /tmp/amtool.out; exit 1; }
fi
pkill -HUP -x alertmanager && echo "Alertmanager reloaded"
SH
# set-frr-interval 15s|5s|1s and set-group-wait 30s|5s|0s: the Runs tab's levers
cat > /usr/local/bin/set-frr-interval <<'SH'
#!/bin/sh
case "$1" in 15s|5s|1s) ;; *) echo "usage: set-frr-interval 15s|5s|1s"; exit 1 ;; esac
t=$1; [ "$t" = 1s ] && t=900ms
awk -v i="$1" -v t="$t" '/job_name: frr$/ {print; print "    scrape_interval: " i; print "    scrape_timeout: " t; f=1; next}
  /job_name:/ {f=0} f && /^    scrape_(interval|timeout): / {next} {print}' \
  /etc/prometheus/prometheus.yml > /tmp/prometheus.yml.new && cat /tmp/prometheus.yml.new > /etc/prometheus/prometheus.yml
reload-prom
SH
cat > /usr/local/bin/set-group-wait <<'SH'
#!/bin/sh
case "$1" in 30s|5s|0s) ;; *) echo "usage: set-group-wait 30s|5s|0s"; exit 1 ;; esac
sed -i "s/^  group_wait: .*/  group_wait: $1/" /etc/alertmanager/alertmanager.yml
reload-am
SH
chmod +x /usr/local/bin/pager /usr/local/bin/pager-log /usr/local/bin/pages-since /usr/local/bin/reload-am \
  /usr/local/bin/set-frr-interval /usr/local/bin/set-group-wait

pgrep -x prometheus >/dev/null || prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 \
  >/var/log/prometheus.log 2>&1 &
pgrep -f /usr/local/bin/pager >/dev/null || (nohup pager >/dev/null 2>&1 &)
pgrep -x alertmanager >/dev/null || (nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --cluster.listen-address= --web.listen-address=0.0.0.0:9093 \
  >/var/log/alertmanager.log 2>&1 &)
pgrep -f grafana-server >/dev/null || (cd /usr/share/grafana && grafana-server --homepath=/usr/share/grafana \
  --config=/etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &)
true
