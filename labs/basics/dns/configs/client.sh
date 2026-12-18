ip link set eth1 mtu 1500
ip addr add 10.0.0.10/24 dev eth1
printf "nameserver 10.0.0.99\n" > /etc/resolv.conf
