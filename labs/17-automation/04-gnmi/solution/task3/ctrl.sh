#!/usr/bin/env bash
set -e
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set \
  --update-path /interface[name=lo1] \
  --update-value '{"admin-state":"enable","description":"gnmi-managed","subinterface":[{"index":0,"ipv4":{"admin-state":"enable","address":[{"ip-prefix":"10.255.20.1/32"}]}}]}' \
  --update-path /network-instance[name=default]/interface[name=lo1.0] \
  --update-value '{}'
