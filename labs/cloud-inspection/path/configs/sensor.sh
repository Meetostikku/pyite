#!/bin/bash
# sensor: the security team's network sensor in vpc-web (subnet tools-a): a traffic mirror target, with tcpdump and Suricata (an intrusion detection system), with the private address its network interface has in the API (10.30.9.10/24). The VPC router
# answers for 10.30.9.1, the subnet's router address.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.9.10/24 dev eth1
ip route replace default via 10.30.9.1 dev eth1
