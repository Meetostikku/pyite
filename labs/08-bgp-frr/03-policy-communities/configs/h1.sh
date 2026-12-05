ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 198.51.100.0/22 via 192.168.1.1
ip route replace 203.0.113.0/24 via 192.168.1.1
