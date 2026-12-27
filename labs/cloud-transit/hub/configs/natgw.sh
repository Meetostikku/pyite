#!/bin/bash
# natgw: the NAT gateway's node in vpc-egress's public subnet, idle until you create the NAT gateway. Its node agent
# then gives it its private address and the source NAT (cloudsync's edge.py).
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip addr replace 10.250.0.41/24 dev eth2
ip link set eth2 mtu 1500 up
ip link set eth1 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node natgw >/dev/null 2>&1 < /dev/null &
