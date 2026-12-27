#!/bin/bash
# hub: the transit gateway, a regional router the cloud runs for you. Its route tables are VRFs, which its node
# agent builds from the API (cloudsync). Ports: eth1 vpc-web's attachment (zone a), eth2 vpc-app's (zone b), eth3
# and eth4 the inspection VPC's attachment, one link per zone it has a subnet in (us-east-1a, us-east-1b), eth5
# the provider's control network.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1
ip addr replace 10.250.0.24/24 dev eth5
ip link set eth5 mtu 1500 up
for p in eth1 eth2 eth3 eth4; do ip link set "$p" mtu 1500 up; done
setsid nohup pyite-cloudsync-agent --node hub >/dev/null 2>&1 < /dev/null &
