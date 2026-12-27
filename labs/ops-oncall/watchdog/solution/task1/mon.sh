# Task 1: an always-firing Watchdog, routed through the pager to the ntfy topic heartbeat; then the pager stops, the
# heartbeat goes stale and the alarm reaches page-you without the pager; the pager starts again and the beat is back.
# Writing whole files from the lab's originals makes it safe to repeat.
set -eu; set -o pipefail 2>/dev/null || true
echo "solution: watchdog task1"
cp /etc/oncall/files/rules.yml /root/oncall/rules.yml
cat >> /root/oncall/rules.yml <<'YML'
  - name: meta
    rules:
      - alert: Watchdog                  # always firing: proves the whole path to a person works
        expr: vector(1)
        labels: {severity: none}
        annotations: {summary: "An alert that should always be firing to certify that Alertmanager is working properly."}
YML
cat > /root/oncall/alertmanager.yml <<'YML'
# Copperleaf's routing: the Watchdog beats through the pager to the topic heartbeat; critical alerts page the person
# on call, warnings open a ticket, everything else is logged.
route:
  receiver: log
  group_by: [alertname, service]
  group_wait: 10s
  group_interval: 30s
  repeat_interval: 1h
  routes:
    - matchers: ['alertname="Watchdog"']
      receiver: heartbeat
      group_wait: 0s
      group_interval: 5s
      repeat_interval: 10s
    - matchers: ['severity="critical"']
      receiver: pager
    - matchers: ['severity="warning"']
      receiver: ticket
inhibit_rules:
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
receivers:
  - name: heartbeat
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=heartbeat&source=watchdog", send_resolved: false}]
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
YML
sed '/^  lee:/a\
  heartbeat: {topic: heartbeat}' /etc/oncall/files/pager.yaml > /root/oncall/pager.yaml
oncall-alerts use yours
wait_for() {   # wait_for SECONDS WORD: until oncall-heartbeat status says WORD (bounds sum to 100 s, #1902)
  for i in $(seq "$1"); do oncall-heartbeat status | grep -q "$2" && return 0; sleep 1; done
  oncall-heartbeat status; return 1
}
wait_for 30 fresh
oncall-heartbeat status
pkill -f 'pyite-pager serve'
wait_for 50 STALE
oncall-heartbeat status
oncall-alerts use yours
wait_for 20 fresh
oncall-heartbeat log | tail -3
