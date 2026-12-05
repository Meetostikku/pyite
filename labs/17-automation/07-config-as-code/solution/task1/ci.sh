#!/usr/bin/env bash
set -e
gnmic -a 192.168.1.1:57400 -u admin -p NokiaSrl1! --skip-verify -e json_ietf \
  set --replace-path /interface[name=lo0] --replace-file /opt/netops/intent/r1-lo0.json
