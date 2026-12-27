#!/bin/sh
# dx2: the circuit's VLAN subinterface (802.1Q tag 102) on the cross-connect port eth1
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip link set eth1 mtu 1500 up
ip link show eth1.102 >/dev/null 2>&1 || ip link add link eth1 name eth1.102 type vlan id 102
ip link set eth1.102 up
ip link set eth2 mtu 1500 up
