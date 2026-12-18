tc qdisc replace dev eth2 parent 10:3 handle 13: red limit 60000 min 6000 max 18000 avpkt 1500 burst 7 bandwidth 4mbit probability 0.1 ecn
