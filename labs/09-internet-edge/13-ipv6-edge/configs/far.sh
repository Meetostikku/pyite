ip addr add 198.51.100.10/24 dev eth1
ip route replace default via 198.51.100.1
# the management network's IPv6 default route would compete with the lab's
ip -6 route del default dev eth0 2>/dev/null
ip -6 addr add 2001:db8:f:1::10/64 dev eth1
ip -6 route replace default via 2001:db8:f:1::1 dev eth1
