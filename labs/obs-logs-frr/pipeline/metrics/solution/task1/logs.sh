# Task 1: a recording rule. Loki's ruler counts FRR's session changes per router and state every 30 s and
# writes the result to Prometheus as the metric bgp:session_changes:count5m.
cat > /etc/loki/rules/fake/bgp.yaml <<'Y'
groups:
  - name: bgp-sessions
    interval: 30s
    rules:
      - record: bgp:session_changes:count5m
        expr: |
          sum by (host, state) (count_over_time({kind="session"} |= "ADJCHANGE" | regexp "in vrf \\S+ (?P<state>Up|Down)" [5m]))
Y
