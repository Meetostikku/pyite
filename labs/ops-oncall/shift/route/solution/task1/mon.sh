# Task 1: your routes in /root/oncall/alertmanager.yml, then in use. Writing the whole file makes it safe to repeat.
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: route task1"
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing, by severity: critical pages the person on call, warnings open a ticket, info is logged.
route:
  receiver: log                 # anything no route below takes: logged, never a page
  group_by: ['...']
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 2m
  routes:
    - matchers: ['severity="critical"']
      receiver: pager-you
      active_time_intervals: [you-shift]
      continue: true            # and go on to the next route: jo's, which is active in jo's shift
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-shift]
    - matchers: ['severity="warning"']
      receiver: ticket
    - matchers: ['severity="info"']
      receiver: log
receivers:
  - name: pager-you
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=you", send_resolved: true}]
  - name: pager-jo
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=jo", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
# oncall-clock: begin
# oncall-clock: end
YML
oncall-alerts use yours
