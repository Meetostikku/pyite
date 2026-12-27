# Task 1: the SNMP pipeline: Prometheus asks snmp_exporter, which walks r1's IF-MIB, every 30 seconds
grep -q 'job_name: snmp' /etc/prometheus/prometheus.yml || cat >> /etc/prometheus/prometheus.yml <<'YML'
  - job_name: snmp
    scrape_interval: 30s
    scrape_timeout: 10s
    metrics_path: /snmp
    params: {module: [if_mib], auth: [public_v2]}
    static_configs:
      - {targets: ['10.255.0.1'], labels: {router: r1}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {target_label: __address__, replacement: '127.0.0.1:9116'}
YML
reload-prom
sleep 32
