#!/bin/sh
# srv1: a plain server on the servers VLAN that authorised users reach.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.30.20/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.30.1
