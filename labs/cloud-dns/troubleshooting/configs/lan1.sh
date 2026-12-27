#!/bin/bash
# lan1: a server in the data center (192.168.10.0/24), behind onprem1. Like every machine there, it asks the data
# center's own DNS server, dcdns (192.168.20.53).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 192.168.10.10/24 dev eth1
ip route replace default via 192.168.10.1 dev eth1
printf 'nameserver 192.168.20.53\n' > /etc/resolv.conf
