# Task 2: your tuned routing in /root/oncall/alertmanager.yml (the whole file: safe to repeat). Task 3 puts it in
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: fatigue task2"
# use once task 1's shift has ended.
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing, by severity: critical pages the person on call, warnings open a ticket, info is logged.
# Tuned after a measured shift: one page per problem, not per label set; no page for a server while the whole
# shop is already paging.
route:
  receiver: log
  group_by: [alertname, service]   # was '...': every customer and every server paged on its own
  group_wait: 10s
  group_interval: 1m
  repeat_interval: 1h              # was 2m: a firing alert paged again every two minutes
  routes:
    - matchers: ['severity="critical"']
      receiver: resolver           # new: never muted, so a page from the last shift hears that its alert ended
      continue: true
    - matchers: ['severity="critical"']
      receiver: pager-you
      active_time_intervals: [you-shift]
      continue: true
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-shift]
    - matchers: ['severity="warning"']
      receiver: ticket
    - matchers: ['severity="info"']
      receiver: log
inhibit_rules:
  # while customers can't reach the shop at all, the per-server WebDown alerts say nothing new
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
receivers:
  - name: pager-you
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=you", send_resolved: true}]
  - name: pager-jo
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=jo", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
  - name: resolver
    webhook_configs: [{url: "http://127.0.0.1:9097/resolved", send_resolved: true}]
# oncall-clock: begin
# oncall-clock: end
YML
# the routing test file: a critical alert now reaches the resolver first, then the person on call
if [ -f /root/oncall/routes-test.txt ]; then sed -i 's/^pager-you,pager-jo /resolver,pager-you,pager-jo /' /root/oncall/routes-test.txt; fi
