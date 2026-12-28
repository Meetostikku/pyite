#!/bin/bash
# db1: a VM in vpc-app's subnet data (10.20.2.0/24) with the private address its network interface has in the API
# (10.20.2.20). It plays Kestrel Water's meter database: a small listener on TCP 5432, PostgreSQL's port, that
# greets every connection with one line. (No database runs here; the network path is what this lab is about.)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 9001 up
ip addr replace 10.20.2.20/24 dev eth1
ip route replace default via 10.20.2.1 dev eth1
pkill -f 'TCP-LISTEN:5432' 2>/dev/null
setsid nohup socat -T5 TCP-LISTEN:5432,fork,reuseaddr SYSTEM:'echo "meterdb on db1: ready"' >/dev/null 2>&1 < /dev/null &
