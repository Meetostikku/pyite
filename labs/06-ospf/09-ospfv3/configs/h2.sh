ip -6 addr add 2001:db8:2::10/64 dev eth1
ip -6 route replace default via 2001:db8:2::1
