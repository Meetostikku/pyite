#!/bin/bash
# inet: a user on the Internet (203.0.113.10), one hop from vpc-web's internet gateway. web1's public address is
# its elastic IP, 198.51.100.10.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 203.0.113.10/24 dev eth1
ip route replace default via 203.0.113.1 dev eth1
