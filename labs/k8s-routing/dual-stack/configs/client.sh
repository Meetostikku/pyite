#!/usr/bin/env bash
# client: a user's machine on leaf2's users' LAN, outside the cluster, with IPv4 and IPv6.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.20.100/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
ip route replace 10.255.0.0/24 via 192.168.20.1
ip route replace 198.51.100.0/24 via 192.168.20.1
sysctl -qw net.ipv6.conf.all.disable_ipv6=0 net.ipv6.conf.eth1.disable_ipv6=0 net.ipv6.conf.eth1.accept_ra=0
ip -6 addr replace 2001:db8:20::100/64 dev eth1 nodad
ip -6 route replace 2001:db8::/32 via 2001:db8:20::1
