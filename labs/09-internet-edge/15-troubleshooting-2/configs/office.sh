# one LAN, two sites' addresses: the main site and the new one
ip addr add 198.18.0.10/24 dev eth1
ip addr add 198.18.1.10/24 dev eth1
ip route replace default via 198.18.0.1
