# Task 2 (siem): a correlation rule. An IDS alert and failed logins from the same address within 5 minutes
# (and on (src_ip) keeps only the addresses found by both sides) is critical. Alertmanager sends critical
# alerts to the receiver soc-oncall; everything else stays in soc-queue.
cat > /etc/loki/rules/fake/soc.yml <<'YML'
groups:
  - name: soc
    interval: 10s
    rules:
      - alert: FirewallPortScan
        expr: count by (src_ip) (sum by (src_ip, dest_port) (count_over_time({job="firewall", src_ip!=""} |= "DROP-IN" | json dest_port [5m]))) > 10
        labels:
          severity: warning
        annotations:
          summary: "{{ $labels.src_ip }} hit more than 10 closed ports in 5 minutes"
      - alert: SSHBruteForce
        expr: sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m])) > 5
        labels:
          severity: warning
        annotations:
          summary: "{{ $value }} failed SSH logins on srv1 from {{ $labels.src_ip }} in 5 minutes"
      - alert: IDSAlertAndSSHFailures
        expr: |
          sum by (src_ip) (count_over_time({job="suricata", src_ip!=""} [5m]))
            and on (src_ip)
          sum by (src_ip) (count_over_time({job="auth", src_ip!=""} |= "Failed password" [5m]))
        labels:
          severity: critical
        annotations:
          summary: "the IDS alerted on {{ $labels.src_ip }}, and srv1 logged failed logins from it"
YML
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: soc-queue
  group_by: [alertname, src_ip]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['severity="critical"']
      receiver: soc-oncall
receivers:
  - name: soc-queue
  - name: soc-oncall
YML
amtool check-config /etc/alertmanager/alertmanager.yml >/dev/null && pkill -HUP -x alertmanager
sleep 25
