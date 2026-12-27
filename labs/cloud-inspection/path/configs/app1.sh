#!/bin/bash
# app1: the payments application server in vpc-app (subnet app-b, zone us-east-1b); pyite/host serves "hello from app1" on port 80, with the private address its network interface has in the API (10.40.2.10/24). The VPC router
# answers for 10.40.2.1, the subnet's router address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.40.2.10/24 dev eth1
ip route replace default via 10.40.2.1 dev eth1
