cat > /etc/sloth/web1.yml <<'YML'
# web1's SLO, for Sloth. One SLO: availability, as the probes from both sites see it.
version: "prometheus/v1"
service: "web1"
labels:
  owner: "noc"
slos:
  - name: "availability"
    objective: 99
    description: "Share of HTTP probes of web1, from both sites, that get a 2xx answer within 800 ms."
    sli:
      raw:
        error_ratio_query: 1 - avg(avg_over_time(probe_success{job="blackbox-http"}[{{.window}}]))
    alerting:
      name: Web1Availability
      annotations:
        summary: "web1's probes are failing faster than the SLO allows"
      page_alert:
        labels:
          severity: page
      ticket_alert:
        labels:
          severity: ticket
YML
sloth generate --no-color --default-slo-period=6h --slo-period-windows-path=/etc/sloth/windows \
  -i /etc/sloth/web1.yml -o /etc/prometheus/rules/web1-slo.yml
