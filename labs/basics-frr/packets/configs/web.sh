ip addr add 198.51.100.10/24 dev eth1
ip link set eth1 mtu 1400
ip route replace default via 198.51.100.1
