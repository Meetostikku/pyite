ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
ip route replace default via 192.168.1.1
# Start with segmentation offloads off so Part 2 can contrast per-segment sk_buffs with GSO super-skbs
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
