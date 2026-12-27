# Ticket 3: critical alerts matched a child route to the receiver "oncall", the paging service retired on
# Dec 15, so every page went to an address nobody answers. Drop the stale route and receiver: critical alerts
# fall through to the top-level receiver, pager.
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: http://127.0.0.1:9099/
        send_resolved: true
YML
amtool check-config /etc/alertmanager/alertmanager.yml
curl -s -X POST http://127.0.0.1:9093/-/reload
sleep 2
