# the brownout ends while the controller is away
sleep 3
tc qdisc del dev eth1 root 2>/dev/null
true
