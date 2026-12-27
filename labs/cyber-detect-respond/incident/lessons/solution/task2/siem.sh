# Task 2: the gap turned into a rule: any server starting a new systemd timer raises an alert.
cat > /etc/loki/rules/fake/ir-1.yaml <<'YML'
groups:
  - name: ir-1-lessons
    interval: 15s
    rules:
      - alert: NewSystemdTimer
        expr: 'sum by (host) (count_over_time({job="syslog"} |~ `systemd\[1\]: Started .+\.timer` [1m])) > 0'
        labels: {severity: medium}
        annotations: {summary: "a new systemd timer started on {{ $labels.host }}"}
YML
