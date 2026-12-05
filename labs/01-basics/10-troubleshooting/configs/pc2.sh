ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
printf "nameserver 192.168.20.5\n" > /etc/resolv.conf
ip addr add 192.168.10.12/24 dev eth1
ip route replace default via 192.168.10.254
