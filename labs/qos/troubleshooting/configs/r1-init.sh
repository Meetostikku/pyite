# r1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip link set eth3 mtu 1500
ip link set eth4 mtu 1500
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress pref 10 handle 1 protocol ip flower action pedit ex munge ip dsfield set 0xb8 retain 0xfc pipe action csum ip
tc qdisc replace dev eth2 root handle 1: htb default 10
tc class add dev eth2 parent 1: classid 1:10 htb rate 4mbit ceil 4mbit
tc qdisc add dev eth2 parent 1:10 handle 10: ets bands 3 strict 2 quanta 2000 priomap 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2
tc filter add dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1 action police rate 64kbit burst 10k drop
tc filter add dev eth2 parent 10: pref 20 handle 1 protocol ip flower ip_tos 0x88/0xfc classid 10:2
tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100
tc qdisc add dev eth2 parent 10:2 handle 102: pfifo limit 100
tc qdisc add dev eth2 parent 10:3 handle 13: red limit 60000 min 6000 max 18000 avpkt 1500 burst 7 bandwidth 4mbit probability 0.1 ecn
