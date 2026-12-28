#!/bin/bash
# meter1: a virtual machine (VM) of the meter-data platform, in vpc-app's second range (10.21.0.0/16), with the
# private address its network interface has in the API (10.21.1.10). The VPC router answers for 10.21.1.1, the subnet's router address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.21.1.10/24 dev eth1
ip route replace default via 10.21.1.1 dev eth1
# pyite/host serves a one-line page on port 80 ("hello from meter1"), which the lab's tests fetch
