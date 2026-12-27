#!/bin/sh
ip addr replace 192.168.12.10/24 dev eth1
ip addr replace 192.168.2.10/24 dev eth2
ip addr replace 192.168.4.10/24 dev eth3
ip link set eth1 up
ip link set eth2 up
ip link set eth3 up
ip route replace default via 192.168.12.1 dev eth1
iperf3 -s -D -p 5202
