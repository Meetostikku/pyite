ip addr add 192.168.1.10/24 dev eth1
ip -6 addr add 2001:db8:1::10/64 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip -6 route replace 2001:db8::/32 via 2001:db8:1::1
