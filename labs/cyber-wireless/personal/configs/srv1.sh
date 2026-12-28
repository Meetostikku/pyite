#!/bin/sh
# srv1: the staff server the laptops reach. Its web server comes from NF_LISTEN (tcp:80).
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null
ip addr add 192.168.30.10/24 dev eth1
ip link set eth1 up
ip route add default via 192.168.30.1 2>/dev/null || true
