#!/bin/sh
# onprem2: the data center's circuit router. Forwarding on, the management default route off, and one 802.1Q
# subinterface per transit virtual interface on the cross-connects: eth1.101 to Direct Connect location 1 (dx1),
# eth2.102 to location 2 (dx2), each with your router's address on the VIF.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up 2>/dev/null; done
ip link show eth1.101 >/dev/null 2>&1 || ip link add link eth1 name eth1.101 type vlan id 110
ip link show eth2.102 >/dev/null 2>&1 || ip link add link eth2 name eth2.102 type vlan id 102
ip link set eth1.101 up
ip link set eth2.102 up
ip addr replace 169.254.101.2/30 dev eth1.101
ip addr replace 169.254.102.2/30 dev eth2.102
