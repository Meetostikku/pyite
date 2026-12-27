# a 5-second outage of path B: every packet r2 sends towards r3 is dropped, then the path is back
tc qdisc replace dev eth1 root netem loss 100%
sleep 5
tc qdisc del dev eth1 root 2>/dev/null
true
