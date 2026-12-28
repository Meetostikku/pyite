ip addr add 10.3.0.10/24 dev eth1
ip route replace default via 10.3.0.1
ip -6 route del default dev eth0 2>/dev/null || true
