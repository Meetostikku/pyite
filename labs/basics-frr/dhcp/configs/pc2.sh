ip link set eth1 mtu 1500
ip link set eth1 address 02:00:00:00:10:02
ip route del default dev eth0 2>/dev/null || true
