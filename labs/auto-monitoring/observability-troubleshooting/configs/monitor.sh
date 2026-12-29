ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null

# Grafana and Alertmanager come baked into the host image (images/host), with Prometheus: the lab
# never downloads at start (no internet at runtime). An image built before them says so and stops.
apk info -e grafana >/dev/null 2>&1 && apk info -e alertmanager >/dev/null 2>&1 || {
  echo "monitor.sh: grafana or alertmanager is missing from this pyite/host image; rebuild it (images/host)" >&2
  exit 1
}
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager \
  /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards \
  /var/lib/grafana/dashboards /var/log/grafana

# Grafana's settings for this lab. The admin password is a lab-only test credential.
cat > /etc/grafana/grafana.ini <<'INI'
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

# prom QUERY: ask the local Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
# gapi PATH [curl options]: call Grafana's HTTP API as the lab's admin user
cat > /usr/local/bin/gapi <<'SH'
#!/bin/sh
p=$1; shift
curl -s -u admin:pyite-lab -H 'Content-Type: application/json' "$@" "http://127.0.0.1:3000$p"
SH
# pager: a stand-in for a paging service. It accepts Alertmanager's webhook POSTs on
# 127.0.0.1:9099 and appends each one, as one line of JSON, to /var/log/pager.jsonl.
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open("/var/log/pager.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"received": time.strftime("%H:%M:%S"), "status": a["status"],
                                    "alertname": a["labels"].get("alertname"), "labels": a["labels"],
                                    "summary": a["annotations"].get("summary", "")}) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 9099), H).serve_forever()
PY
chmod +x /usr/local/bin/prom /usr/local/bin/gapi /usr/local/bin/pager

# ---------------------------------------------------------------------------------------------------------
# This lab starts where auto-observability-alerts ended: Prometheus scraping the routers' node_exporters and
# r1's FRR exporter, recording rules, alerting rules, Alertmanager and the pager, and Grafana with the
# Routers dashboard provisioned. Then came the week of Dec 14.
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['127.0.0.1:9093']
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
  - job_name: routers
    static_configs:
      - targets: ['10.255.0.1:9100']
        labels: {router: r1}
      - targets: ['10.255.0.2:9100']
        labels: {router: r2}
      - targets: ['10.255.0.3:9100']
        labels: {router: r3}
  - job_name: frr
    static_configs:
      - targets: ['10.255.0.1:9500']
        labels: {router: r1}
YML
# Dec 16, "tidy the recording rules: shorter windows so the graphs react faster" (pull request #31)
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_receive_bits:rate1m
        expr: rate(node_network_receive_bytes_total{device=~"eth.*"}[4s]) * 8
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[4s]) * 8
      - record: router:node_network_transmit_bits:rate1m
        expr: sum by (router) (instance_device:node_network_transmit_bits:rate1m)
YML
cat > /etc/prometheus/rules/alerts.yml <<'YML'
groups:
  - name: alerts
    interval: 5s
    rules:
      - alert: BGPPeerDown
        expr: frr_bgp_peer_up == 0
        for: 20s
        labels: {severity: critical}
        annotations:
          summary: "{{ $labels.router }} has no BGP session to {{ $labels.peer }}"
      - alert: InterfaceErrors
        expr: increase(node_network_receive_errs_total[2m]) > 0
        for: 1m
        labels: {severity: warning}
        annotations:
          summary: "{{ $labels.router }} {{ $labels.device }} is receiving errored frames"
      - alert: TargetDown
        expr: up == 0
        for: 30s
        labels: {severity: warning}
        annotations:
          summary: "Prometheus cannot scrape {{ $labels.instance }} (job {{ $labels.job }})"
YML
# Dec 15: the team moved from the old paging service to the pager on this host (change CHG-2270)
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['severity="critical"']
      receiver: oncall
receivers:
  - name: pager
    webhook_configs:
      - url: http://127.0.0.1:9099/
        send_resolved: true
  - name: oncall
    webhook_configs:
      - url: http://192.168.1.99:9099/
        send_resolved: true
YML
cat > /var/lib/grafana/dashboards/routers.json <<'JSON'
{
  "uid": "routers",
  "title": "Routers",
  "time": {"from": "now-15m", "to": "now"},
  "refresh": "10s",
  "schemaVersion": 39,
  "templating": {"list": [{
    "name": "router", "label": "Router", "type": "query",
    "datasource": {"type": "prometheus", "uid": "prom"},
    "query": {"query": "label_values(up{job=\"routers\"}, router)", "refId": "routerVar"},
    "definition": "label_values(up{job=\"routers\"}, router)",
    "refresh": 1, "multi": true, "includeAll": true,
    "current": {"text": "All", "value": "$__all"}
  }]},
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Traffic sent per interface",
     "gridPos": {"x": 0, "y": 0, "w": 16, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
     "targets": [{"refId": "A",
       "expr": "instance_device:node_network_transmit_bits:rate1m{router=~\"$router\"}",
       "legendFormat": "{{router}} {{device}}"}]},
    {"id": 2, "type": "stat", "title": "BGP sessions up (r1's view)",
     "gridPos": {"x": 16, "y": 0, "w": 8, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "none"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "sum(frr_bgp_peer_up)"}]}
  ]
}
JSON
cat > /etc/grafana/provisioning/datasources/prometheus.yaml <<'YML'
apiVersion: 1
datasources:
  - name: Prometheus
    uid: prom
    type: prometheus
    access: proxy
    url: http://127.0.0.1:9090
    isDefault: true
YML
cat > /etc/grafana/provisioning/dashboards/pyite.yaml <<'YML'
apiVersion: 1
providers:
  - name: pyite
    type: file
    allowUiUpdates: false
    options:
      path: /var/lib/grafana/dashboards
YML

# the pager's record of the week: warnings arrived as usual
cat > /var/log/pager.jsonl <<'LOG'
{"received": "09:12:40", "status": "firing", "alertname": "InterfaceErrors", "labels": {"alertname": "InterfaceErrors", "device": "eth2", "instance": "10.255.0.2:9100", "job": "routers", "router": "r2", "severity": "warning"}, "summary": "r2 eth2 is receiving errored frames"}
{"received": "09:19:10", "status": "resolved", "alertname": "InterfaceErrors", "labels": {"alertname": "InterfaceErrors", "device": "eth2", "instance": "10.255.0.2:9100", "job": "routers", "router": "r2", "severity": "warning"}, "summary": "r2 eth2 is receiving errored frames"}
LOG

# start the stack, as the team's host does at boot
nohup /usr/local/bin/pager >/dev/null 2>&1 &
prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager \
  --web.listen-address=127.0.0.1:9093 --cluster.listen-address= >/var/log/alertmanager.log 2>&1 &
grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
