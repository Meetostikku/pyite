# the broadband line toward hq at its real rate: 2 Mbit/s, with a deep first-in, first-out buffer
tc qdisc replace dev eth1 root tbf rate 2mbit burst 16kbit latency 300ms
