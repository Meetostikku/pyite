ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ip -6 addr add 2001:db8:20::10/64 dev eth1
ip -6 route replace default via 2001:db8:20::1
