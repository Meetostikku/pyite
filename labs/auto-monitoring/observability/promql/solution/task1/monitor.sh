# Task 1: record each interface's bits per second, received and sent, every 5 seconds
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_receive_bits:rate1m
        expr: rate(node_network_receive_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[1m]) * 8
YML
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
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
if pgrep -x prometheus >/dev/null; then pkill -HUP -x prometheus; else
  prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
    --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
fi
sleep 12
