# Task 1: Prometheus samples r1's interface counters every 2 seconds
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 2s
scrape_configs:
  - job_name: r1-interfaces
    static_configs:
      - targets: ['192.168.1.1:9100']
YML
pkill -x prometheus; sleep 1
prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
  --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
sleep 10
