ip link set eth1 mtu 1500
ip addr add 192.168.3.10/24 dev eth1
ip route replace default via 192.168.3.1
ethtool -K eth1 tso off gso off gro off >/dev/null 2>&1
# the backup software's own setting: "network priority: highest"
tc qdisc add dev eth1 clsact
tc filter add dev eth1 egress protocol ip flower ip_proto tcp dst_port 5201 action pedit ex munge ip dsfield set 0xb8 retain 0xfc pipe action csum ip
