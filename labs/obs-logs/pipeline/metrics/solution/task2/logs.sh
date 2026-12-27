# Task 2: an alert rule beside it: three Downs of one session within 10 minutes
grep -q 'alert: BGPSessionFlapping' /etc/loki/rules/fake/bgp.yaml || cat >> /etc/loki/rules/fake/bgp.yaml <<'Y'
      - alert: BGPSessionFlapping
        expr: |
          sum by (host, peer) (count_over_time({kind="session"} |= "ADJCHANGE" |= " Down" | regexp "neighbor (?P<peer>[0-9.]+)" [10m])) >= 3
        labels: {severity: warning}
        annotations:
          summary: "BGP session to {{ $labels.peer }} on {{ $labels.host }} went down {{ $value }} times in 10 minutes"
Y
