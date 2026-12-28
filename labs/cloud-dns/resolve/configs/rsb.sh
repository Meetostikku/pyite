#!/bin/bash
# rsb: vpc-data's Route 53 Resolver, the DNS service a cloud runs for every VPC. Like the VPC router, you never log in
# to it in a real cloud; here its node agent applies what cloudsync derives from the API: the addresses 10.30.0.2
# (base + 2) and 169.254.169.253, the private zones associated with vpc-data and the rules associated with it,
# in Unbound and NSD (see /var/log/cloudsync.log). eth1 faces the VPC router (vrb eth3); eth2
# is on the provider network, its path to the Internet's DNS (pubdns, 10.250.0.53).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1 net.ipv6.conf.eth2.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.250.0.32/24 dev eth2
ip link set eth2 mtu 1500 up
setsid nohup pyite-cloudsync-agent --server http://10.250.0.5:5001 --node rsb >/dev/null 2>&1 < /dev/null &
