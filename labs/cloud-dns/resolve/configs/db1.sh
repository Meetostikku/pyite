#!/bin/bash
# db1: a VM in vpc-data (10.30.1.10). Its resolver is vpc-data's base + 2, 10.30.0.2.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.1.10/24 dev eth1
ip route replace default via 10.30.1.1 dev eth1
printf 'nameserver 10.30.0.2\n' > /etc/resolv.conf
