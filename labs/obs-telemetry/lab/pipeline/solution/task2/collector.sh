#!/bin/sh
# Task 2: Prometheus scrapes gnmic's output every 10 s
cat > /etc/prometheus/scrape.d/gnmic.yml <<'YML'
scrape_configs:
  - job_name: gnmic
    scrape_interval: 10s
    static_configs: [{targets: ["127.0.0.1:9804"]}]
YML
prom-reload
sleep 22
