ip link set eth1 mtu 1500   # standard server MTU; containerlab veths default to 9500 and the fabric adds 50 bytes of VXLAN (#200)
ip addr add 192.168.10.20/24 dev eth1
