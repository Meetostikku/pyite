ip link set eth1 mtu 1500   # match leaf access ip-mtu 1500; containerlab veths default to 9500 (#195)
ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip route replace 192.168.0.0/16 via 192.168.1.1
