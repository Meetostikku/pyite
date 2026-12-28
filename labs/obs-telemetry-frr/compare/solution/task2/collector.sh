# Task 2: a fast pull: r1's node_exporter again, in a job of its own, every second
grep -q 'job_name: node-fast' /etc/prometheus/prometheus.yml || cat >> /etc/prometheus/prometheus.yml <<'YML'
  - job_name: node-fast
    scrape_interval: 1s
    scrape_timeout: 900ms
    static_configs:
      - {targets: ['10.255.0.1:9100'], labels: {router: r1}}
YML
reload-prom
sleep 30
