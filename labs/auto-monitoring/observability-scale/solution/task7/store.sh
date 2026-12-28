# Task 7: store watches the watchers: an alert when it can't scrape a Prometheus server, to both Alertmanagers
cat > /etc/prometheus/rules/meta.yml <<'YML'
groups:
  - name: meta
    rules:
      - alert: PrometheusDown
        expr: up{job="prometheus"} == 0
        for: 30s
        labels: {severity: critical}
        annotations:
          summary: "store cannot scrape the Prometheus server on {{ $labels.monitor }}"
YML
promtool check rules /etc/prometheus/rules/meta.yml
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
rule_files:
  - /etc/prometheus/rules/*.yml
scrape_configs:
  - job_name: prometheus
    static_configs:
      - targets: ['192.168.1.10:9090']
        labels: {monitor: mon1}
      - targets: ['192.168.2.10:9090']
        labels: {monitor: mon2}
      - targets: ['127.0.0.1:9090']
        labels: {monitor: store}
alerting:
  alertmanagers:
    - static_configs:
        - targets: ['192.168.1.10:9093', '192.168.2.10:9093']
YML
promtool check config /etc/prometheus/prometheus.yml
promctl reload
# wait for the dead man's switch to page, and to resolve when the Watchdog comes back (about 5 minutes)
for i in $(seq 100); do
  jq -rs '[.[] | select(.alertname == "DeadMansSwitch") | .status] | unique | join(" ")' /var/log/pager.jsonl | grep -q 'firing resolved' && break
  sleep 5
done
curl -s http://127.0.0.1:9098/
