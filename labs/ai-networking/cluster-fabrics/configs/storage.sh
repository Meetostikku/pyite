#!/bin/sh
ip addr replace 192.168.10.10/24 dev eth1
ip link set eth1 up
ip route replace default via 192.168.10.1 dev eth1
