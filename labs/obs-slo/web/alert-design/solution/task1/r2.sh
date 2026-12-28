# slo-web-burn left a light loss on path B: take it off
tc qdisc del dev eth1 root 2>/dev/null
true
