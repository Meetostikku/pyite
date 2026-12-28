#!/bin/sh
# srv1: the office server on the server VLAN. Its web server comes from NF_LISTEN (tcp:80).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.20/24 dev eth1
ip route add default via 192.168.30.1 2>/dev/null || true
