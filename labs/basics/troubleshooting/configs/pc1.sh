ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
printf "nameserver 192.168.20.5\n" > /etc/resolv.conf
