#!/usr/bin/env bash
set -e
timeout 6 gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify \
  subscribe \
  --path /interface[name=ethernet-1/2]/statistics \
  --mode stream --stream-mode sample --sample-interval 2s \
  --format event > /tmp/sample-counters.json || true
