#!/bin/sh
# hub2: the second region's transit gateway. Ports: eth1 vpc-west's attachment, eth2 the link to the first
# region's hub, eth3 the provider's control network.
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.32/24 dev eth3
ip link set eth3 mtu 1500 up
for p in eth1 eth2; do ip link set "$p" mtu 1500 up; done
setsid nohup pyite-cloudsync-agent --node hub2 >/dev/null 2>&1 < /dev/null &
