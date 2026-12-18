# Task 3: one declarative pipeline: interface counters every 3 s, BGP state every 5 s
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 3s
scrape_configs:
  - job_name: r1-interfaces
    static_configs:
      - targets: ['192.168.1.1:9100']
  - job_name: r1-bgp
    scrape_interval: 5s
    static_configs:
      - targets: ['192.168.1.1:9342']
YML
if pgrep -x prometheus >/dev/null; then pkill -HUP -x prometheus; else
  prometheus --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/var/lib/prometheus \
    --web.listen-address=127.0.0.1:9090 >/var/log/prometheus.log 2>&1 &
fi
sleep 12
