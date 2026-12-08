ip link set eth1 mtu 1500   # standard server MTU, like h1; containerlab veths default to 9500 (#200)
ip addr add 203.0.113.10/24 dev eth1
ip route replace default via 203.0.113.1
