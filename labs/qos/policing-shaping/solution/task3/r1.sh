tc qdisc replace dev eth2 root handle 1: tbf rate 3800kbit burst 3000 limit 30000
