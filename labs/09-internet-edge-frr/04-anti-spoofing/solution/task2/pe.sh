# Task 2: cust (eth2) may send from the prefix it announces, and from the link itself
tc qdisc replace dev eth2 clsact
tc filter del dev eth2 ingress 2>/dev/null
tc filter add dev eth2 ingress pref 10 protocol ip flower src_ip 203.0.113.0/24 action pass
tc filter add dev eth2 ingress pref 20 protocol ip flower src_ip 10.0.1.0/31 action pass
tc filter add dev eth2 ingress pref 30 protocol ip flower action drop
