ip addr add 192.168.10.20/24 dev eth1
ip link set eth1 up
ip route replace 192.168.0.0/16 via 192.168.10.1
