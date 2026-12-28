#!/bin/bash
# igw: vpc-web's internet gateway. eth1 faces the VPC router (cloudsync puts the link's address on it), eth2 the
# Internet (203.0.113.1, the lab's; a real gateway's outside is the provider's network). cloudsync makes the
# one-to-one NAT of each elastic IP address here; in this module a gateway route table on the VPC router also
# decides where traffic arriving from here goes first.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 203.0.113.1/24 dev eth2
ip link set eth2 mtu 1500 up
ip addr replace 10.250.0.25/24 dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node igw >/dev/null 2>&1 < /dev/null &
