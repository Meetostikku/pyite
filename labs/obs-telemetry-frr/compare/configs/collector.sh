# collector: the telemetry collector on r3's LAN, 192.168.100.10. Prometheus 2.52 (:9090) stores what it
# scrapes; Grafana 11.0 (:3000) draws it; snmp_exporter 0.26 (127.0.0.1:9116) turns SNMP walks into a page. Every router is reached on its loopback, through r3.
ip addr add 192.168.100.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
ip route replace 10.0.0.0/8 via 192.168.100.1
ip route replace 192.168.0.0/16 via 192.168.100.1
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/grafana/provisioning/datasources \
  /etc/grafana/provisioning/dashboards /var/lib/grafana/dashboards /var/log/grafana

# The lab's starting Prometheus: tel-pipeline-frr's two jobs, every 15 seconds
[ -f /etc/prometheus/prometheus.yml.lab ] || {
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 15s
  evaluation_interval: 15s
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

# The lab's Grafana dashboard, "One counter, three pipelines": r1 eth2's bits per second sent, as each
# pipeline sees it (irate: from each series' last two samples)
cat > /var/lib/grafana/dashboards/compare.json <<'JSON'
{"uid": "compare", "title": "One counter, three pipelines", "schemaVersion": 39, "time": {"from": "now-10m", "to": "now"},
 "refresh": "5s",
 "panels": [
  {"id": 1, "type": "timeseries", "title": "r1 eth2, bits per second sent",
   "gridPos": {"x": 0, "y": 0, "w": 24, "h": 12}, "datasource": {"type": "prometheus", "uid": "prom"},
   "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
   "targets": [
     {"refId": "A", "expr": "8 * irate(ifHCOutOctets{job=\"snmp\",ifName=\"eth2\"}[2m])", "legendFormat": "SNMP, 30 s"},
     {"refId": "B", "expr": "8 * irate(node_network_transmit_bytes_total{job=\"node\",router=\"r1\",device=\"eth2\"}[1m])", "legendFormat": "node_exporter, 15 s"},
     {"refId": "C", "expr": "8 * irate(node_network_transmit_bytes_total{job=\"node-fast\",device=\"eth2\"}[1m])", "legendFormat": "node_exporter, fast job"}]}
 ]}
JSON

# set-fast-interval 1s|2s|5s: change the node-fast job's scrape interval and reload (the Runs tab's lever)
cat > /usr/local/bin/set-fast-interval <<'SH'
#!/bin/sh
case "$1" in 1s|2s|5s) ;; *) echo "usage: set-fast-interval 1s|2s|5s"; exit 1 ;; esac
t=$1; [ "$t" = 1s ] && t=900ms
awk -v i="$1" -v t="$t" '/job_name: node-fast/ {f=1} /job_name:/ && !/node-fast/ {f=0}
  f && /^    scrape_interval: / {print "    scrape_interval: " i; next}
  f && /^    scrape_timeout: / {print "    scrape_timeout: " t; next} {print}' \
  /etc/prometheus/prometheus.yml > /tmp/prometheus.yml.new && cat /tmp/prometheus.yml.new > /etc/prometheus/prometheus.yml
reload-prom
SH
# peaks [minutes]: the highest rate each pipeline showed for r1 eth2 in the last few minutes (default 3),
# in Mbit/s, from each series' own samples (irate: the last two samples at every point)
cat > /usr/local/bin/peaks <<'SH'
#!/bin/sh
m=${1:-3}
q() { curl -s --get --data-urlencode "query=$2" http://127.0.0.1:9090/api/v1/query | jq -r --arg n "$1" '"\($n) \((.data.result[0].value[1] // "0") | tonumber | . / 1e6 * 100 | round / 100) Mbit/s"'; }
q snmp_30s "max_over_time(irate(ifHCOutOctets{job=\"snmp\",ifName=\"eth2\"}[2m])[${m}m:1s]) * 8"
q node_15s "max_over_time(irate(node_network_transmit_bytes_total{job=\"node\",router=\"r1\",device=\"eth2\"}[1m])[${m}m:1s]) * 8"
q node_fast "max_over_time(irate(node_network_transmit_bytes_total{job=\"node-fast\",device=\"eth2\"}[1m])[${m}m:1s]) * 8"
SH
chmod +x /usr/local/bin/set-fast-interval /usr/local/bin/peaks

pgrep -x prometheus >/dev/null || prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 \
  >/var/log/prometheus.log 2>&1 &
pgrep -x snmp_exporter >/dev/null || (nohup snmp_exporter --config.file=/etc/prometheus/snmp.yml \
  --web.listen-address=127.0.0.1:9116 >/var/log/snmp_exporter.log 2>&1 &)
pgrep -f grafana-server >/dev/null || (cd /usr/share/grafana && grafana-server --homepath=/usr/share/grafana \
  --config=/etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &)
true
