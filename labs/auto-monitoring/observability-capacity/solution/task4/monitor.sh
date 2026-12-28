# Task 4: headroom = the share of the circuit the 95th percentile leaves free
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
      - record: instance_device:node_network_transmit_bits:p95_15m_rate30s
        expr: quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s[15m])
      - record: instance_device:link_headroom:ratio
        expr: |
          1 - instance_device:node_network_transmit_bits:p95_15m_rate30s
            / on (router, device) link_capacity_bits
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'instance_device:link_headroom:ratio'
