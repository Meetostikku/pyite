# Task 4: an alert on the textfile counter, which keeps the evidence of a session drop between scrapes
sleep 65   # a quiet minute, so increase()[1m] no longer sees Task 3's pull
grep -q BGPSessionReset /etc/prometheus/rules/bgp.yml || cat >> /etc/prometheus/rules/bgp.yml <<'YML'
      - alert: BGPSessionReset
        expr: increase(bgp_neighbor_connections_dropped_total[1m]) > 0
        labels: {severity: page}
        annotations:
          summary: "{{ $labels.router }}: BGP session to {{ $labels.peer }} went down and came back"
YML
reload-prom
sleep 2
