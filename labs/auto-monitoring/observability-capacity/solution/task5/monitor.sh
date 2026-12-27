# Task 5: predict each rate 10 minutes ahead from the last 2 minutes, and alert when the prediction passes
# the circuit's capacity for 30 s (the lab's stand-in for "full within 4 weeks", from weeks of history).
# The window is shorter than the 3-minute ramp below, so it holds only this ramp, never Task 2's earlier one.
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
      - record: instance_device:node_network_transmit_bits:predict10m_rate30s
        expr: predict_linear(instance_device:node_network_transmit_bits:rate30s[2m], 600)
      - alert: LinkFullSoon
        expr: |
          instance_device:node_network_transmit_bits:predict10m_rate30s
            > on (router, device) link_capacity_bits
        for: 30s
        labels: {severity: warning}
        annotations:
          summary: "{{ $labels.router }} {{ $labels.device }} is on course to fill its circuit within 10 minutes"
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 10
p() { prom 'instance_device:node_network_transmit_bits:predict10m_rate30s{router="r1",device="eth2"}' | awk '{print $NF}'; }
a() { curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '.data.alerts[] | {alertname: .labels.alertname, state, activeAt}'; }
echo "$(date +%T) step 3M $(p)"; a; iperf3 -c 10.255.0.3 -b 3M -t 45 -f m | grep sender
echo "$(date +%T) step 6M $(p)"; a; iperf3 -c 10.255.0.3 -b 6M -t 45 -f m | grep sender
echo "$(date +%T) step 9M $(p)"; a; iperf3 -c 10.255.0.3 -b 9M -t 45 -f m | grep sender
echo "$(date +%T) step 12M $(p)"; a; iperf3 -c 10.255.0.3 -b 12M -t 45 -f m | grep sender
date +%T; prom 'instance_device:node_network_transmit_bits:predict10m_rate30s{router="r1",device="eth2"}'; a
sleep 40
cat /var/log/pager.jsonl
