#!/bin/sh
# hub: the transit gateway's Linux side. Ports: eth1 vpc-app's attachment (MTU 8500, as AWS documents for VPC
# attachments), eth2 the Internet side, where cloudsync puts every VPN tunnel's outside address, eth3 the provider's
# control network.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.23/24 dev eth3
ip link set eth3 mtu 1500 up
ip link set eth1 mtu 8500 up
ip link set eth2 mtu 1500 up
# The Internet's route for the tunnel endpoints' packets (203.0.113.0/24, placed on eth2 by cloudsync), which no
# cloud API holds: by source address, out through inet.
ip route replace default via 203.0.113.1 dev eth2 onlink table 211
ip rule add pref 50 from 203.0.113.0/24 lookup 211 2>/dev/null
setsid nohup pyite-cloudsync-agent --node hub >/dev/null 2>&1 < /dev/null &
