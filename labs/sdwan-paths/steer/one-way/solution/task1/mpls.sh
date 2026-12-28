tc qdisc del dev eth1 root 2>/dev/null
tc qdisc replace dev eth2 root netem delay 40ms
