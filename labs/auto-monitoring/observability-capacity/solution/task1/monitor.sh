# Task 1: record each interface's sending rate in bits per second, over a 30-second window (the lab's
# stand-in for the 5-minute window that billing and capacity reports use)
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'instance_device:node_network_transmit_bits:rate30s{router="r1"}'
