#!/bin/sh
# Task 3: r1 learns each node's pod /24, via the node, so host-gw pods reach across r1; saved to the startup config.
vtysh -c 'configure terminal' -c 'ip route 10.42.0.0/24 192.168.10.10' -c 'ip route 10.42.1.0/24 192.168.10.11' \
  -c 'ip route 10.42.2.0/24 192.168.20.13' -c 'end' -c 'write memory' >/dev/null
