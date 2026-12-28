# r2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
tc qdisc replace dev eth1 root netem delay 10ms limit 1000
tc qdisc replace dev eth2 root netem delay 10ms limit 1000
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress pref 10 handle 1 protocol ip flower src_ip 192.168.3.0/24 action pedit ex munge ip dsfield set 0 retain 0xfc pipe action csum ip
