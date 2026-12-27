# Ticket 1, the fault itself: 900 ms of delay on everything r2 sends towards r3, longer than the probes' 800 ms
tc qdisc del dev eth1 root 2>/dev/null
tc qdisc show dev eth1
