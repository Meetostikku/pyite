#!/bin/bash
# za, zb: a zone host, the stand-in for one availability zone's buildings, power and network. It is a plain
# bridge between the VPC router and the zone's VM: everything in zone a hangs off za, so switching za off (the
# Faults lever's "node off") takes the whole zone down at once, while zone b runs on.
pkill lldpd 2>/dev/null
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up
