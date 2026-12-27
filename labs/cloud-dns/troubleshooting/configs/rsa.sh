#!/bin/bash
# rsa: vpc-app's Route 53 Resolver, the DNS service a cloud runs for every VPC. Like the VPC router, you never log in
# to it in a real cloud; here its node agent applies what cloudsync derives from the API: the addresses 10.20.0.2
# (base + 2) and 169.254.169.253, the private zones associated with vpc-app, the resolver endpoints' addresses and
# the forwarding rules, in Unbound and NSD (see /var/log/cloudsync.log). eth1 faces the VPC router (vra eth6); eth2
# is on the provider network, its path to the Internet's DNS (pubdns, 10.250.0.53).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1 net.ipv6.conf.eth2.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.250.0.31/24 dev eth2
ip link set eth2 mtu 1500 up
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node rsa >/dev/null 2>&1 < /dev/null &
