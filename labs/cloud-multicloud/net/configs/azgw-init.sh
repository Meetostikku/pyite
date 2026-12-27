#!/bin/sh
# azgw: forwarding on, the management default route off
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up; done
