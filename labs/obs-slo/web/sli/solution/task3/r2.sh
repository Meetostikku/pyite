# 60 ms more on each packet r2 sends towards r3, for 50 seconds, then back to normal
tc qdisc replace dev eth1 root netem delay 60ms
sleep 50
tc qdisc del dev eth1 root 2>/dev/null
true
