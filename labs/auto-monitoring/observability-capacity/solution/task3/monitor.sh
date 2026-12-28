# Task 3: the 95th percentile of the 30-second rates over the last 15 minutes, as a recording rule
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
      - record: instance_device:node_network_transmit_bits:p95_15m_rate30s
        expr: quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s[15m])
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'instance_device:node_network_transmit_bits:p95_15m_rate30s{router="r1",device="eth2"}'
