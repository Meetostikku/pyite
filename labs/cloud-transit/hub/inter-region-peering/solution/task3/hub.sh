#!/bin/sh
# Task 3, the us-east-1 end of the peering link: this lab's delay, 40 ms on every packet hub sends to hub2
tc qdisc replace dev eth7 root netem delay 40ms
