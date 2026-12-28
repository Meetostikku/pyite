ip link set eth2 up
ip addr replace 192.168.3.10/24 dev eth2
ip route replace 10.255.0.1/32 via 192.168.3.1
