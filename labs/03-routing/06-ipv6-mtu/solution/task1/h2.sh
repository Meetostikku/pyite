# let Packet Too Big (ICMPv6 type 2) in again
tc filter del dev eth1 ingress pref 2 2>/dev/null || true
