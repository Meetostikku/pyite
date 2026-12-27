#!/bin/sh
# Task 3: let the Service ranges in through K8S-IN, then ask the nodes to send their routes again.
set -eu
vtysh -c 'configure terminal' \
  -c 'ip prefix-list K8S-SVC seq 10 permit 10.43.0.0/16' \
  -c 'ip prefix-list K8S-SVC seq 20 permit 198.51.100.0/24 le 32' \
  -c 'route-map K8S-IN permit 20' -c 'match ip address prefix-list K8S-SVC' -c 'end' \
  -c 'clear bgp ipv4 unicast * soft in' </dev/null >/dev/null
sleep 10
