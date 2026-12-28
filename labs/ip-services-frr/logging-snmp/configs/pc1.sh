ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null || true
