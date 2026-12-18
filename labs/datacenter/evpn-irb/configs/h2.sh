ip link set eth1 mtu 1500   # standard server MTU; containerlab veths default to 9500 and the fabric adds 50 bytes of VXLAN (#200)
ip addr add 192.168.20.20/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.20.1
