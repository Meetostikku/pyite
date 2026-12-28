# a 3-second blip: path B drops everything, then is back; then a minute for any alert to show
tc qdisc replace dev eth1 root netem loss 100%
sleep 3
tc qdisc del dev eth1 root 2>/dev/null
sleep 62
true
