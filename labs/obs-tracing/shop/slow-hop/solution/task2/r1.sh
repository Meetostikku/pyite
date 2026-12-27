# Task 2: 40 ms of delay on everything r1 sends to r2
tc qdisc replace dev eth4 root netem delay 40ms
