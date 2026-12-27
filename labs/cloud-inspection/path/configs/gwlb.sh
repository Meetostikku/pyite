#!/bin/bash
# gwlb: the gateway load balancer and its endpoint, two things a cloud runs for you. eth1 is the load balancer's
# network interface in the inspection VPC (subnet gwlb-a); eth2 is the gateway load balancer endpoint in vpc-web
# (subnet inspect-a), joined to it by the provider's private link. cloudsync builds the rest once the API has
# them: the Geneve tunnels (UDP 6081) to each healthy appliance and the per-flow choice between them.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv4.ip_forward=1
ip link set eth1 mtu 1500 up
ip link set eth2 mtu 1500 up
ip addr replace 10.250.0.26/24 dev eth3
ip link set eth3 mtu 1500 up
setsid nohup pyite-cloudsync-agent --node gwlb >/dev/null 2>&1 < /dev/null &
