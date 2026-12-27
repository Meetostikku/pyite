cat > /etc/prometheus/rules/sli.yml <<'YML'
# web1's SLIs per site, over the last minute: good probes / valid probes. Every probe is valid.
groups:
  - name: web1-sli
    rules:
      # availability: the share of HTTP probes that got a 2xx answer within the module's 800 ms
      - record: sli:availability:ratio_rate1m
        expr: avg by (site) (avg_over_time(probe_success{job="blackbox-http"}[1m]))
      # latency: the share of HTTP probes that succeeded in under 100 ms
      - record: sli:latency:ratio_rate1m
        expr: avg by (site) (avg_over_time((probe_success{job="blackbox-http"} * (probe_duration_seconds{job="blackbox-http"} < bool 0.1))[1m:1s]))
YML
prom-reload
