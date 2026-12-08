#!/bin/sh
ip addr add 192.168.2.10/24 dev eth1
ip link set eth1 up
ip route replace default via 192.168.2.1 dev eth1
ip route add 192.168.4.0/24 via 192.168.2.254 dev eth1
