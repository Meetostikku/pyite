#!/bin/sh
# inet: forwards both IPv4 and IPv6
ip route del default dev eth0 2>/dev/null || true
ip -6 route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up; done
