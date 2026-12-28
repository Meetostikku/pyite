# a heavy fault: path B drops everything for 40 seconds
tc qdisc replace dev eth1 root netem loss 100%
sleep 40
tc qdisc del dev eth1 root 2>/dev/null
true
