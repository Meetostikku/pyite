cat > /etc/prometheus/scrape.d/blackbox.yml <<'YML'
# The probes of web1: each site's blackbox_exporter, asked once a second. Prometheus sends the target and
# the module as URL parameters; relabeling turns the target into the instance label and the site's
# exporter into the address actually scraped.
scrape_configs:
  - job_name: blackbox-http
    metrics_path: /probe
    params: {module: [http_2xx]}
    static_configs:
      - {targets: ["http://web1/"], labels: {site: a, __exporter: "172.31.1.2:9115"}}
      - {targets: ["http://web1/"], labels: {site: b, __exporter: "172.31.2.2:9115"}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {source_labels: [__exporter], target_label: __address__}
  - job_name: blackbox-icmp
    metrics_path: /probe
    params: {module: [icmp]}
    static_configs:
      - {targets: ["web1"], labels: {site: a, __exporter: "172.31.1.2:9115"}}
      - {targets: ["web1"], labels: {site: b, __exporter: "172.31.2.2:9115"}}
    relabel_configs:
      - {source_labels: [__address__], target_label: __param_target}
      - {source_labels: [__param_target], target_label: instance}
      - {source_labels: [__exporter], target_label: __address__}
YML
prom-reload
