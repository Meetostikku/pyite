#!/bin/bash
# inet: the Internet. A web server on 203.0.113.80 (pyite/host serves "hello from inet" on port 80), the path from
# the transit gateway's VPN endpoints (203.0.113.2 and .3) to the data center's customer gateway (198.51.100.10),
# and the way to the cloud's public addresses, through the internet gateway.
pkill lldpd 2>/dev/null
ip route del default dev eth0 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.disable_ipv6=1
ip addr replace 203.0.113.80/32 dev lo
ip addr replace 192.0.2.0/31 dev eth1
ip addr replace 203.0.113.1/29 dev eth2
ip addr replace 198.51.100.0/31 dev eth3
for p in eth1 eth2 eth3; do ip link set "$p" mtu 1500 up; done
ip route replace 198.51.100.10/32 via 198.51.100.1 dev eth3
# every other public address (the elastic IP addresses moto hands out) is behind the internet gateway
ip route replace default via 192.0.2.1 dev eth1
