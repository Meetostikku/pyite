#!/bin/sh
# Task 1: SNMP into Prometheus: snmp_exporter walks r1's IF-MIB each time Prometheus asks, every 30 s
svc start snmp_exporter
cat > /etc/prometheus/scrape.d/snmp.yml <<'YML'
scrape_configs:
  - job_name: r1-snmp
    scrape_interval: 30s
    metrics_path: /snmp
    params: {module: [if_mib], auth: [lab_ro], target: ["172.16.3.1"]}
    static_configs: [{targets: ["127.0.0.1:9116"], labels: {source: r1}}]
YML
prom-reload
sleep 35
