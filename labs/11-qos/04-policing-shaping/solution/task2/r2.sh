tc qdisc add dev eth1 clsact 2>/dev/null || true
tc filter del dev eth1 ingress pref 10 2>/dev/null || true
tc filter add dev eth1 ingress pref 10 protocol all matchall action police rate 4mbit burst 16k drop
