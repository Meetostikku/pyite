# let the other ICMPv6 errors in too: Destination Unreachable (1), Time Exceeded (3), Parameter Problem (4)
for t in 1 3 4; do tc filter del dev eth1 ingress pref $t 2>/dev/null || true; done
