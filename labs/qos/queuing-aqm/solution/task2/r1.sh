tc qdisc del dev eth2 parent 1:10 2>/dev/null || true
tc qdisc add dev eth2 parent 1:10 handle 10: ets bands 3 strict 1 quanta 3000 2000 priomap 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2 2
tc filter add dev eth2 parent 10: pref 10 handle 1 protocol ip flower ip_tos 0xb8/0xfc classid 10:1
tc filter add dev eth2 parent 10: pref 20 handle 1 protocol ip flower ip_tos 0x88/0xfc classid 10:2
tc qdisc add dev eth2 parent 10:1 handle 101: pfifo limit 100
tc qdisc add dev eth2 parent 10:2 handle 102: pfifo limit 100
tc qdisc add dev eth2 parent 10:3 handle 103: pfifo limit 100
