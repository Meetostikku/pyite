# Task 1: an alerting rule on frr_exporter's BGP peer state
cat > /etc/prometheus/rules/bgp.yml <<'YML'
groups:
  - name: bgp
    rules:
      - alert: BGPPeerDown
        expr: frr_bgp_peer_state == 0
        labels: {severity: page}
        annotations:
          summary: "{{ $labels.router }}: BGP session to {{ $labels.peer }} is down"
YML
reload-prom
sleep 2
