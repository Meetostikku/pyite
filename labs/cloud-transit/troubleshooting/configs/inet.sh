#!/bin/bash
# inet: the Internet. A web server on 203.0.113.80 (pyite/host serves "hello from inet" on port 80), and the way to
# the cloud's public addresses (the elastic IP addresses moto hands out), through the internet gateway.
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.disable_ipv6=1
ip addr replace 203.0.113.80/32 dev lo
ip addr replace 192.0.2.0/31 dev eth1
ip link set eth1 mtu 1500 up
ip route replace default via 192.0.2.1 dev eth1
