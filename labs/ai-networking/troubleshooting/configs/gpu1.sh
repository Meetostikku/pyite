#!/bin/sh
sysctl -qw net.ipv4.tcp_ecn=1
ip addr replace 192.168.1.10/24 dev eth1
ip link set eth1 mtu 1500
ip link set eth1 up
ip route replace default via 192.168.1.1 dev eth1
