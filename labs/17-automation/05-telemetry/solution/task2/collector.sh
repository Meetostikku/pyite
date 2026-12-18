#!/usr/bin/env bash
set -e
rm -f /tmp/onchange-events.json
timeout 8 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/oper-state \
  --mode stream --stream-mode on-change \
  --format event > /tmp/onchange-events.json &
SUB_PID=$!
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"disable"' >/dev/null
sleep 2
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --update-path /interface[name=ethernet-1/2]/admin-state --update-value '"enable"' >/dev/null
wait "$SUB_PID" || true
