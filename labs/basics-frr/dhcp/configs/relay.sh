ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
ip addr add 192.168.10.2/24 dev eth1
ip route replace default via 192.168.10.1
# no relay running yet: Task 2 starts one
