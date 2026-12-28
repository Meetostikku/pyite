#!/bin/bash
# za, zb: a zone host, the stand-in for one availability zone's buildings, power and network. It is a bridge between
# the VPC router and the zone's VM: everything in zone a hangs off za, so switching za off (the Faults lever's "node
# off") takes the whole zone down at once, while zone b runs on. Once your code creates the zone's NAT gateway
# (availability-zones, Part 5), the zone host plays it too: cloudsync's node agent puts it in a VRF of its own,
# reached by a VLAN over the same bridge, so it shares the zone's fate. eth3 is the zone host's side of the
# provider's control network, for that agent only.
pkill lldpd 2>/dev/null
ip link add br0 type bridge mcast_snooping 0
for i in eth1 eth2; do
  ip link set "$i" mtu 1500
  ip link set "$i" master br0
  ip link set "$i" up
done
ip link set br0 mtu 1500 up
h=$(cat /etc/hostname)
case $h in za) a=10.250.0.33 ;; zb) a=10.250.0.34 ;; esac
ip addr replace "$a/24" dev eth3
ip link set eth3 mtu 1500 up
# nothing on the control network is routed: the cloud's data plane never reaches the API
sysctl -qw net.ipv4.conf.eth3.forwarding=0 2>/dev/null
setsid nohup pyite-cloudsync-agent --node "$h" >/dev/null 2>&1 < /dev/null &
