#!/bin/sh
# hub: the transit gateway's Linux side. Ports: eth1-eth4 the attachments of vpc-prod, vpc-dev, vpc-shared and
# vpc-egress; eth5 the outside port where cloudsync puts the VPN's two tunnel endpoints (203.0.113.2 and .3, through
# inet); eth6 the provider's control network; eth7 the link to the second region's hub (hub2).
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.31/24 dev eth6
ip link set eth6 mtu 1500 up
for p in eth1 eth2 eth3 eth4 eth5 eth7; do ip link set "$p" mtu 1500 up; done
# The tunnels' packets leave toward the Internet by source address: the Internet's route back to the customer
# gateway, which no cloud API holds.
ip route replace default via 203.0.113.1 dev eth5 onlink table 211
ip rule add pref 50 from 203.0.113.2 lookup 211 2>/dev/null
ip rule add pref 51 from 203.0.113.3 lookup 211 2>/dev/null
setsid nohup pyite-cloudsync-agent --node hub >/dev/null 2>&1 < /dev/null &
