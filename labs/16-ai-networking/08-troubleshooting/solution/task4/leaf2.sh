#!/bin/sh
tc qdisc del dev eth3 parent 1:10 2>/dev/null || true
tc qdisc add dev eth3 parent 1:10 handle 13: red limit 60000 min 6000 max 18000 avpkt 1500 burst 7 bandwidth 8mbit probability 0.1 ecn
