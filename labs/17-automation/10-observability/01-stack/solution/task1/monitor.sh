# Task 1: Prometheus scrapes itself and the three routers' node_exporters every 5 seconds
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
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
