# Task 3: the node job keeps only the interface metrics the team graphs and alerts on, and drops
# the loopback and the management interface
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
    metric_relabel_configs:
      - source_labels: [__name__]
        regex: 'node_network_(receive|transmit)_(bytes|packets|errs|drop)_total|node_network_(up|carrier_changes_total|mtu_bytes)'
        action: keep
      - source_labels: [device]
        regex: 'lo|eth0'
        action: drop
  - job_name: frr
    static_configs:
      - {targets: ['10.255.0.1:9342'], labels: {router: r1}}
      - {targets: ['10.255.0.2:9342'], labels: {router: r2}}
      - {targets: ['10.255.0.3:9342'], labels: {router: r3}}
YML
reload-prom
sleep 17
