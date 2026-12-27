#!/bin/sh
# Task 4: what's left of a flap between two scrapes: node_exporter's carrier counter, in a rule of its own
cat > /etc/prometheus/rules.d/flap.yml <<'YML'
groups:
  - name: flap
    rules:
      - alert: LinkFlapFRR
        expr: increase(node_network_carrier_changes_total{job="r1-node", device=~"eth[12]"}[1m]) > 0
        annotations:
          summary: "r1's {{ $labels.device }} lost its carrier at least once in the last minute"
YML
prom-reload
sleep 2
