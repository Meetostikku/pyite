#!/bin/sh
ip addr add 192.168.4.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip route replace default via 192.168.4.1 dev eth1
