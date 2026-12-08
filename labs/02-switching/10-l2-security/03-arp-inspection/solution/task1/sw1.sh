tc qdisc add dev eth3 clsact 2>/dev/null
tc filter del dev eth3 ingress pref 20 2>/dev/null
tc filter del dev eth3 ingress pref 21 2>/dev/null
tc filter add dev eth3 ingress pref 20 protocol arp flower arp_sip 192.168.1.66 arp_sha 02:00:00:00:00:66 action pass
tc filter add dev eth3 ingress pref 21 protocol arp flower action drop
