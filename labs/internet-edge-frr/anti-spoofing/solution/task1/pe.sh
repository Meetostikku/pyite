# Task 1: BCP 38 on the broadband LAN (eth1), as a tc flower filter list
tc qdisc replace dev eth1 clsact
tc filter del dev eth1 ingress 2>/dev/null
tc filter add dev eth1 ingress pref 10 protocol ip flower src_ip 198.51.100.0/24 action pass
tc filter add dev eth1 ingress pref 20 protocol ip flower action drop
