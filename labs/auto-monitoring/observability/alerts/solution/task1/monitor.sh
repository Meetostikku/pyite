# Task 1: alerting rules in Prometheus, Alertmanager routing them to the pager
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
pgrep -f "python3 /usr/local/bin/pager" >/dev/null || nohup /usr/local/bin/pager >/dev/null 2>&1 &
if pgrep -x alertmanager >/dev/null; then pkill -HUP -x alertmanager; else
  alertmanager --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/var/lib/alertmanager \
    --web.listen-address=127.0.0.1:9093 --cluster.listen-address= >/var/log/alertmanager.log 2>&1 &
fi
pkill -HUP -x prometheus
sleep 12
