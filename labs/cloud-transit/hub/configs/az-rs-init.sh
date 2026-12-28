#!/bin/sh
# az-rs: a stand-in for Azure Route Server, an FRR BGP speaker in vnet-hub's RouteServerSubnet (10.30.2.4).
# Real Route Server is a managed service with two instances; this is one, and it forwards no packets.
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1500 up
sysctl -qw net.ipv4.ip_forward=0
