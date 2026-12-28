#!/usr/bin/env bash
set -e
mkdir -p /etc/gnmic
cat > /etc/gnmic/telemetry.yaml <<'EOF'
username: admin
password: NokiaSrl1!
skip-verify: true
encoding: json_ietf

targets:
  r1:
    address: 192.168.1.1:57400

subscriptions:
  if-counters:
    paths:
      - /interface[name=ethernet-1/2]/statistics
    stream-mode: sample
    sample-interval: 3s
  if-state:
    paths:
      - /interface[name=ethernet-1/2]/oper-state
    stream-mode: target-defined

outputs:
  file-out:
    type: file
    filename: /tmp/telemetry-stream.json
    format: event
EOF

rm -f /tmp/telemetry-stream.json
timeout 7 gnmic --config /etc/gnmic/telemetry.yaml subscribe || true
