#!/usr/bin/env bash
set -e
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set \
  --replace-path /interface[name=lo0]/subinterface[index=0]/ipv4 \
  --replace-value '{"admin-state":"enable","address":[{"ip-prefix":"10.255.10.1/32"}]}'
