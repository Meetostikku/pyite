# monitor: Prometheus scraping the three routers every 5 s, Alertmanager, and a pager, as the series
# auto-observability left them (without Grafana). Started once, when the lab starts.
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager

# prom QUERY: ask the local Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
# pager: a stand-in for a paging service. It accepts Alertmanager's webhook POSTs on
# 127.0.0.1:9099 and appends each alert, as one line of JSON, to /var/log/pager.jsonl.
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
chmod +x /usr/local/bin/prom /usr/local/bin/pager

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
YML
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: http://127.0.0.1:9099/
        send_resolved: true
YML

nohup /usr/local/bin/pager >/dev/null 2>&1 &
prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager \
  --web.listen-address=127.0.0.1:9093 --cluster.listen-address= >/var/log/alertmanager.log 2>&1 &
