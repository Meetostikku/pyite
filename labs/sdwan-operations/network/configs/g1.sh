# g1: a host on 10.101.0.0/24, its edge router is 10.101.0.1
ip addr add 10.101.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.101.0.1
