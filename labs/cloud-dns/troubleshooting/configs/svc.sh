#!/bin/bash
# svc: the lab's stand-in for two cloud services, each serving "hello from svc" on port 80 (the real ones speak
# HTTPS on 443). Its "public" addresses are the lab's values: the object store (S3) at 198.18.10.10, in the range
# 198.18.10.0/24 that the lab's S3 prefix list holds, and the monitoring service at 198.18.20.10. eth2 is the
# provider's own network to the object store (10.255.9.1/31), the path a gateway endpoint's route leads to. An
# interface endpoint puts its network interface on eth1, with an address in your subnet endpoints, and the node
# agent translates what arrives there to the service (cloudsync builds it; nothing is on eth1 before). eth3 is on the
# provider control network, for the node agent.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1 net.ipv6.conf.eth2.disable_ipv6=1 net.ipv6.conf.eth3.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip link set eth2 mtu 1500 up
ip addr replace 10.255.9.1/31 dev eth2
ip addr replace 198.18.10.10/32 dev lo
ip addr replace 198.18.20.10/32 dev lo
ip addr replace 10.250.0.40/24 dev eth3
ip link set eth3 mtu 1500 up
# replies from the object store's address go back the way its requests came: the provider's network on eth2
ip route replace default via 10.255.9.0 dev eth2 table 100
ip rule add pref 100 from 198.18.10.0/24 lookup 100 2>/dev/null
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node svc >/dev/null 2>&1 < /dev/null &
