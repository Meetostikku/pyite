ip link set eth1 mtu 1500
ip addr add 192.168.11.10/24 dev eth1
ip route replace default via 192.168.11.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
sysctl -qw net.ipv4.tcp_rmem="4096 16384 65536"
