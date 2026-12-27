ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# one TCP segment per packet in captures (tcp-segments-latency explains offloads)
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
