#!/bin/bash
# pc1: alice's computer, plugged into the PC port on the back of her phone. It asks DHCP for an
# address in whatever VLAN its untagged frames land in: the data VLAN.
ip link set eth1 up
setsid bash -c 'for i in $(seq 1 20); do udhcpc -i eth1 -x hostname:pc1 -q -n -t 3 -T 2 && break; sleep 2; done' \
  </dev/null >/var/log/dhcp.log 2>&1 &
