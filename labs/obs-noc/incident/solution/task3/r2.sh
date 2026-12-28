# Task 3: the r2–r4 link drops packets on r2's side (eth2); take the netem qdisc away
tc qdisc del dev eth2 root 2>/dev/null || true
