#!/bin/sh
# az-nva: the network virtual appliance (NVA), a Linux VM running FRR, with one network interface in vnet-hub's
# subnet snet-nva (10.30.1.4; its default gateway is the subnet's .1, the fabric). A fresh Linux VM forwards
# nothing: forwarding is off here until Task 2.
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1500 up
sysctl -qw net.ipv4.ip_forward=0
sysctl -qw net.ipv4.conf.all.send_redirects=0
sysctl -qw net.ipv4.conf.eth1.send_redirects=0
