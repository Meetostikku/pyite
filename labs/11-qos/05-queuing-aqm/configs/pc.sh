ip link set eth1 mtu 1500
ip addr add 192.168.3.10/24 dev eth1
ip route replace default via 192.168.3.1
# one TCP segment per packet, so queues count real packets
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
