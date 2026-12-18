ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route replace default via 192.168.2.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# 256 KB max receive buffer: plenty for the 50 KB baseline BDP, too small for a 400 ms path (500 KB BDP)
sysctl -w net.ipv4.tcp_rmem="4096 87380 262144" >/dev/null
sysctl -w net.ipv4.tcp_window_scaling=1 >/dev/null
