#!/bin/sh
# Task 1: on-change subscriptions to srl1's link to r1 and its BGP session with r1, written to a file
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
YML
rm -f /var/log/tel-events.json
gnmic-ctl start events
sleep 3
