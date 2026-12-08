ip link set eth1 mtu 1500
ip addr add 192.168.10.11/24 dev eth1
ip route replace default via 192.168.10.1
mkdir -p /root/answers
