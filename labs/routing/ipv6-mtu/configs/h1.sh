# west office client, IPv6 only, a standard 1500-byte Ethernet MTU
ip link set eth1 mtu 1500
ip -6 addr add 2001:db8:1::10/64 dev eth1
ip -6 route del default dev eth0 2>/dev/null     # the management network's IPv6 default route
ip -6 route add default via 2001:db8:1::1 dev eth1
