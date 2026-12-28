#!/bin/sh
# Task 5: the FRR router is pulled: Prometheus scrapes r1's two exporters every 15 s
cat > /etc/prometheus/scrape.d/r1.yml <<'YML'
scrape_configs:
  - job_name: r1-node
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9100"], labels: {source: r1}}]
  - job_name: r1-frr
    scrape_interval: 15s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
prom-reload
sleep 20
