#!/bin/sh
# r1: the inter-VLAN gateway. eth1 is a trunk to sw1 carrying VLANs 10, 20 and 30. It routes between
# the three subnets (staff, contractor, servers). Static addressing; no DHCP in this lab.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
sysctl -qw net.ipv4.ip_forward=1
ip link set eth1 up
for v in 10 20 30; do
  ip link add link eth1 name eth1.$v type vlan id $v 2>/dev/null || true
  ip link set eth1.$v up
  ip addr add 192.168.$v.1/24 dev eth1.$v
done
ip route del default dev eth0 2>/dev/null || true
