#!/bin/sh
# isp1 and isp2: the providers. No ops LAN (they aren't Copperleaf's). isp2 moved Copperleaf's circuit onto a new
# access tunnel weeks ago: its side of the link to edge2 has an MTU of 1400, edge2's has 1500 (netops/ops#2 says so).
ip route del default dev eth0 2>/dev/null
[ "$(hostname)" = isp2 ] && ip link set eth1 mtu 1400
true
