# Task 2: while LinkOutputDrops fires on a router, hold back that router's BGPPeerDown and LinkDown
grep -q '^inhibit_rules:' /etc/alertmanager/alertmanager.yml || cat >> /etc/alertmanager/alertmanager.yml <<'YML'
inhibit_rules:
  - source_matchers: ['alertname="LinkOutputDrops"']
    target_matchers: ['alertname=~"BGPPeerDown|LinkDown"']
    equal: [host]
YML
amtool check-config /etc/alertmanager/alertmanager.yml >/dev/null && curl -s -X POST http://127.0.0.1:9093/-/reload
# wait (up to 100 s; each solution step must end within 120 s) for the drill's BGPPeerDown, held back by the rule
end=$(( $(date +%s) + 100 ))
while [ "$(date +%s)" -lt "$end" ]; do
  n=$(curl -s 'http://127.0.0.1:9093/api/v2/alerts?inhibited=true' | jq '[.[] | select(.labels.alertname == "BGPPeerDown") | select((.status.inhibitedBy | length) > 0)] | length')
  [ "${n:-0}" -gt 0 ] && break; sleep 2
done
