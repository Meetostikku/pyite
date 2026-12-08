#!/bin/sh
ip addr replace 192.168.11.10/24 dev eth1
ip addr replace 192.168.1.10/24 dev eth2
ip addr replace 192.168.3.10/24 dev eth3
ip link set eth1 up
ip link set eth2 up
ip link set eth3 up
ip route replace default via 192.168.11.1 dev eth1
