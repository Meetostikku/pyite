#!/bin/sh
# Task 4: r1's frr_exporter scraped once a second too, as a job of its own, to see what it costs
cat > /etc/prometheus/scrape.d/r1-frr-1s.yml <<'YML'
scrape_configs:
  - job_name: r1-frr-1s
    scrape_interval: 1s
    scrape_timeout: 1s
    static_configs: [{targets: ["172.16.3.1:9342"], labels: {source: r1}}]
YML
prom-reload
sleep 65
