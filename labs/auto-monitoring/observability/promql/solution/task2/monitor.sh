# Task 2: one more rule, the total each router sends, summed over its interfaces
cat > /etc/prometheus/rules/network.yml <<'YML'
groups:
  - name: network
    interval: 5s
    rules:
      - record: instance_device:node_network_receive_bits:rate1m
        expr: rate(node_network_receive_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: instance_device:node_network_transmit_bits:rate1m
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[1m]) * 8
      - record: router:node_network_transmit_bits:rate1m
        expr: sum by (router) (instance_device:node_network_transmit_bits:rate1m)
YML
pkill -HUP -x prometheus
sleep 12
