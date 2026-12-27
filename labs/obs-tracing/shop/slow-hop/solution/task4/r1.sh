# Task 4: read the delay, then take it off
tc -s qdisc show dev eth4
tc qdisc del dev eth4 root 2>/dev/null || true
