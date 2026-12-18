#!/bin/sh
tc qdisc replace dev eth3 parent 1:10 handle 13: red limit 60000 min 6000 max 18000 avpkt 1500 burst 7 bandwidth 6mbit probability 0.1 ecn
