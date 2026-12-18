ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
