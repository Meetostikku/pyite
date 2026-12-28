#!/bin/sh
# Task 2: Alertmanager pages the pager hook; gnmic posts an alert when the link goes down, and resolves it when it comes up
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, source, interface, peer]
  group_wait: 1s
  group_interval: 5s
  repeat_interval: 1h
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:5001/", send_resolved: true}]
YML
svc start alertmanager
cat > /etc/gnmic/events.yaml <<'YML'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf
targets:
  srl1: {address: "172.16.1.1:57400"}
subscriptions:
  state:
    paths:
      - "/interface[name=ethernet-1/2]/oper-state"
      - "/network-instance[name=default]/protocols/bgp/neighbor[peer-address=10.0.1.1]/session-state"
    stream-mode: on-change
outputs:
  log:
    type: file
    filename: /var/log/tel-events.json
    format: event
    event-processors: [link-down, link-up]
processors:
  link-down:
    event-trigger:
      condition: '.values["/srl_nokia-interfaces:interface/oper-state"] == "down"'
      actions: [page]
  link-up:
    event-trigger:
      condition: '.values["/srl_nokia-interfaces:interface/oper-state"] == "up"'
      actions: [resolve]
actions:
  page:
    name: page
    type: http
    method: POST
    url: http://127.0.0.1:9093/api/v2/alerts
    headers: {Content-Type: application/json}
    timeout: 5s
    body: '[{"labels": {"alertname": "LinkDownGNMI", "source": "{{ index .Input.Tags "source" }}", "interface": "{{ index .Input.Tags "interface_name" }}"}}]'
  resolve:
    name: resolve
    type: http
    method: POST
    url: http://127.0.0.1:9093/api/v2/alerts
    headers: {Content-Type: application/json}
    timeout: 5s
    body: '[{"labels": {"alertname": "LinkDownGNMI", "source": "{{ index .Input.Tags "source" }}", "interface": "{{ index .Input.Tags "interface_name" }}"}, "endsAt": "2000-01-01T00:00:00Z"}]'
YML
n0=$(wc -l < /var/log/tel-events.json 2>/dev/null || echo 0)
gnmic-ctl restart events
# r1's pull (r1.sh) comes right after this file, so wait until both ends are ready, or the "down" event is
# lost and only the resolution reaches the pager (#1775): Alertmanager answers /-/ready, and gnmic's
# subscription has sent its first values (the on-change sync), up to 60 s on a loaded machine.
i=0; until curl -sf -o /dev/null 127.0.0.1:9093/-/ready || [ $i -ge 60 ]; do sleep 1; i=$((i + 1)); done
i=0; until [ "$(wc -l < /var/log/tel-events.json 2>/dev/null || echo 0)" -gt "$n0" ] || [ $i -ge 60 ]; do sleep 1; i=$((i + 1)); done
sleep 1
