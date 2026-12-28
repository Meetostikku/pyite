# collector: the telemetry collector on r3's LAN, 192.168.100.10. Prometheus 2.52 (:9090) stores what it
# scrapes; Grafana 11.0 (:3000) draws it. Every router is reached on its loopback, through r3.
ip addr add 192.168.100.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
ip route replace 10.0.0.0/8 via 192.168.100.1
ip route replace 192.168.0.0/16 via 192.168.100.1
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/grafana/provisioning/datasources \
  /etc/grafana/provisioning/dashboards /var/lib/grafana/dashboards /var/log/grafana

# The lab's starting Prometheus: it scrapes only itself, every 15 seconds
[ -f /etc/prometheus/prometheus.yml.lab ] || {
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 15s
  evaluation_interval: 15s
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['127.0.0.1:9090']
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

# The lab's Grafana dashboard, "Telemetry pipeline", provisioned from a file: what each router sends
# on each interface, and how many samples each scrape brings in and keeps
cat > /var/lib/grafana/dashboards/pipeline.json <<'JSON'
{"uid": "pipeline", "title": "Telemetry pipeline", "schemaVersion": 39, "time": {"from": "now-15m", "to": "now"},
 "refresh": "10s",
 "panels": [
  {"id": 1, "type": "timeseries", "title": "Bits per second sent, per router and interface",
   "gridPos": {"x": 0, "y": 0, "w": 24, "h": 9}, "datasource": {"type": "prometheus", "uid": "prom"},
   "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
   "targets": [{"refId": "A", "expr": "8 * rate(node_network_transmit_bytes_total{job=\"node\"}[1m])",
                "legendFormat": "{{router}} {{device}}"}]},
  {"id": 2, "type": "timeseries", "title": "Samples per scrape: scraped and kept",
   "gridPos": {"x": 0, "y": 9, "w": 24, "h": 8}, "datasource": {"type": "prometheus", "uid": "prom"},
   "targets": [{"refId": "A", "expr": "scrape_samples_scraped{job=~\"node|frr\"}", "legendFormat": "{{router}} {{job}} scraped"},
               {"refId": "B", "expr": "scrape_samples_post_metric_relabeling{job=~\"node|frr\"}", "legendFormat": "{{router}} {{job}} kept"}]}
 ]}
JSON

# set-scrape-interval 15s|5s|1s: change Prometheus's global scrape interval and reload (the Runs tab's
# lever uses it). A job with its own scrape_interval keeps that one.
cat > /usr/local/bin/set-scrape-interval <<'SH'
#!/bin/sh
case "$1" in 15s|5s|1s) ;; *) echo "usage: set-scrape-interval 15s|5s|1s"; exit 1 ;; esac
t=$1; [ "$t" = 1s ] && t=900ms
awk -v i="$1" -v t="$t" '/^  scrape_timeout: / {next}
  /^  scrape_interval: / {print "  scrape_interval: " i; print "  scrape_timeout: " t; next} {print}' \
  /etc/prometheus/prometheus.yml > /tmp/prometheus.yml.new && cat /tmp/prometheus.yml.new > /etc/prometheus/prometheus.yml
reload-prom
SH
# pipeline-numbers: the numbers the Runs tab reads at the end of a run
cat > /usr/local/bin/pipeline-numbers <<'SH'
#!/bin/sh
q() { curl -s --get --data-urlencode "query=$2" http://127.0.0.1:9090/api/v1/query | jq -r --arg n "$1" '"\($n) \(.data.result[0].value[1] // "none")"'; }
q r1_scraped 'scrape_samples_scraped{job="node",router="r1"}'
q r1_kept 'scrape_samples_post_metric_relabeling{job="node",router="r1"}'
q appended_per_s 'rate(prometheus_tsdb_head_samples_appended_total[20s])'
q head_series 'prometheus_tsdb_head_series'
q r1_scrape_ms '1000 * scrape_duration_seconds{job="node",router="r1"}'
SH
chmod +x /usr/local/bin/set-scrape-interval /usr/local/bin/pipeline-numbers

pgrep -x prometheus >/dev/null || prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 \
  >/var/log/prometheus.log 2>&1 &
pgrep -f grafana-server >/dev/null || (cd /usr/share/grafana && grafana-server --homepath=/usr/share/grafana \
  --config=/etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &)
true
