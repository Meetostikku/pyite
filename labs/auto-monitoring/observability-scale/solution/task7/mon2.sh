# Task 7: a Watchdog alert that always fires, routed to the dead man's switch on store every 30 s
cat > /etc/prometheus/rules/meta.yml <<'YML'
groups:
  - name: meta
    rules:
      - alert: Watchdog
        expr: vector(1)
        labels: {severity: none}
        annotations:
          summary: "Always firing: proves the whole alerting pipeline works"
YML
promtool check rules /etc/prometheus/rules/meta.yml
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, router]
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 4h
  routes:
    - matchers: ['alertname="Watchdog"']
      receiver: deadman
      group_wait: 0s
      group_interval: 15s
      repeat_interval: 30s
receivers:
  - name: pager
    webhook_configs:
      - url: http://192.168.3.10:9099/
        send_resolved: true
  - name: deadman
    webhook_configs:
      - url: http://192.168.3.10:9098/
        send_resolved: false
YML
amtool check-config /etc/alertmanager/alertmanager.yml
amctl reload
promctl reload
# the test: this replica's Prometheus stops 40 s from now, for 3 minutes, while store watches
setsid sh -c 'sleep 40; promctl stop; sleep 180; promctl start' >/dev/null 2>&1 < /dev/null &
