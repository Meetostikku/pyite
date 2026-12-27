# Task 1: Prometheus scrapes both exporters on all three routers, each target labeled with its router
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
reload-prom
sleep 17
