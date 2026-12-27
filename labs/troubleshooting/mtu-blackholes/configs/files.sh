#!/bin/sh
ip addr add 192.168.3.10/24 dev eth1
ip link set eth1 mtu 1500 up
ip route replace default via 192.168.3.1 dev eth1
nft add table ip filter
nft add chain ip filter input '{ type filter hook input priority 0; policy accept; }'
nft add rule ip filter input icmp type destination-unreachable icmp code frag-needed counter drop
