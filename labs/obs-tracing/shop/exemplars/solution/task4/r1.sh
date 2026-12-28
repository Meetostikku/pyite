# Task 4: 150 ms on r1 to r2: every order now takes over 250 ms
tc qdisc replace dev eth4 root netem delay 150ms
