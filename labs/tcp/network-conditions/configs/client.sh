ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# one TCP segment per packet in captures (tcp-segments-latency explains offloads)
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# start on classic Reno + 3-DupACK (no RACK) + passive ECN so Parts 3-5 show the contrast
sysctl -w net.ipv4.tcp_recovery=0 >/dev/null
sysctl -w net.ipv4.tcp_congestion_control=reno >/dev/null
sysctl -w net.ipv4.tcp_ecn=2 >/dev/null
