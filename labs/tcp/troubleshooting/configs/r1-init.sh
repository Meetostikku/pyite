# r1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
sh -c 'for i in eth1 eth2 eth4 eth5; do ip link set $i mtu 1500; done'
ip link set eth3 mtu 1400
tc qdisc replace dev eth5 root netem delay 25ms rate 20mbit limit 400
tc qdisc replace dev eth2 root netem loss 3%
tc qdisc replace dev eth4 clsact
tc filter replace dev eth4 ingress pref 10 protocol ip flower ip_proto tcp dst_ip 192.168.20.10 tcp_flags 0x02/0x12 action pedit munge offset 56 u32 set 0x01010101 pipe action csum tcp
