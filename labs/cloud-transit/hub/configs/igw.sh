#!/bin/bash
# igw: the internet gateway's node, idle until you create the internet gateway for vpc-egress. Its node agent then
# builds the link to r-egress and the one-to-one NAT of each elastic IP address. eth2 faces the Internet (inet);
# that side is the Internet's, not in any cloud API, so it is set here.
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
ip addr replace 10.250.0.42/24 dev eth3
ip link set eth3 mtu 1500 up
ip addr replace 192.0.2.1/31 dev eth2
ip link set eth2 mtu 1500 up
ip link set eth1 mtu 1500 up
ip route replace default via 192.0.2.0 dev eth2
setsid nohup pyite-cloudsync-agent --node igw >/dev/null 2>&1 < /dev/null &
