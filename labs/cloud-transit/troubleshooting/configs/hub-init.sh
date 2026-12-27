#!/bin/sh
# hub: the transit gateway's Linux side. Ports: eth1-eth4 the attachments of vpc-prod, vpc-dev, vpc-shared and
# vpc-egress; eth6 the provider's control network.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.31/24 dev eth6
ip link set eth6 mtu 1500 up
for p in eth1 eth2 eth3 eth4; do ip link set "$p" mtu 1500 up; done
setsid nohup pyite-cloudsync-agent --node hub >/dev/null 2>&1 < /dev/null &
