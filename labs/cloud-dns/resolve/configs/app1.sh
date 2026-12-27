#!/bin/bash
# app1: a virtual machine (VM) in vpc-app, with the private address its network interface has in the API
# (10.20.1.10). The VPC router answers for 10.20.1.1; the resolver is the VPC's base + 2, 10.20.0.2, which is what
# the default DHCP options set (AmazonProvidedDNS) hands a VM.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.20.1.10/24 dev eth1
ip route replace default via 10.20.1.1 dev eth1
printf 'nameserver 10.20.0.2\n' > /etc/resolv.conf
# pyite/host serves a one-line page on port 80 ("hello from app1")
