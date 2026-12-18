#!/bin/sh
ip addr add 192.168.1.10/24 dev eth1
ip -6 addr add 2001:db8:1::10/64 dev eth1
ip link set eth1 mtu 1500 up
ip route replace default via 192.168.1.1 dev eth1
ip -6 route del default dev eth0 2>/dev/null || true
ip -6 route replace default via 2001:db8:1::1 dev eth1
