cat > /etc/alertmanager/alertmanager.yml <<'YML'
# Alertmanager on monitor: one group per service; pages to the on-call phone, the rest to the ticket queue.
route:
  receiver: ticket-queue
  group_by: [service]
  group_wait: 10s          # wait for the rest of a failure's alerts before the first message
  group_interval: 30s
  repeat_interval: 1h
  routes:
    - matchers: ['severity="page"']
      receiver: oncall-phone
receivers:
  - name: oncall-phone
    webhook_configs: [{url: "http://127.0.0.1:9099/page", send_resolved: true}]
  - name: ticket-queue
    webhook_configs: [{url: "http://127.0.0.1:9099/ticket", send_resolved: true}]
YML
am-reload
