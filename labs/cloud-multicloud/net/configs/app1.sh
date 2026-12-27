#!/bin/bash
# app1: a virtual machine (VM) in vpc-app with the private address its network interface has in the API
# (10.20.1.10). The VPC router answers for 10.20.1.1. Its MTU is 9001, as on current EC2 instance types inside a VPC.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 9001 up
ip addr replace 10.20.1.10/24 dev eth1
ip route replace default via 10.20.1.1 dev eth1
# pyite/host serves /srv on port 80 ("hello from app1"); report.bin is the 2 MB file the large transfers fetch
mkdir -p /srv && head -c 2000000 /dev/urandom > /srv/report.bin
