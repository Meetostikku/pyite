# inet: "the Internet". Every public address in the lab is on one of its links, so it routes them all from its
# connected routes. pop2 is far from branch 1: the tunnel's packets to it (UDP port 51821) wait 20 ms on the way
# there, and pop2 delays them 20 ms on the way back. Its traffic to the web sites is not delayed: a PoP sits close to
# the sites, in a big data center; the distance is between the branch and the PoP (the Runs tab's lever changes it).
for _ in $(seq 60); do ip link show eth4 >/dev/null 2>&1 && break; sleep 0.5; done
tc qdisc del dev eth4 root 2>/dev/null
tc qdisc add dev eth4 root handle 1: prio
tc qdisc add dev eth4 parent 1:3 handle 30: netem delay 20ms
tc filter add dev eth4 parent 1: protocol ip prio 1 u32 match ip protocol 17 0xff match ip dport 51821 0xffff flowid 1:3
