tc qdisc add dev eth3 clsact 2>/dev/null
tc filter del dev eth3 ingress pref 30 2>/dev/null
tc filter add dev eth3 ingress pref 30 protocol all flower dst_mac ff:ff:ff:ff:ff:ff action police pkts_rate 5 pkts_burst 5 conform-exceed drop/pipe action pass
