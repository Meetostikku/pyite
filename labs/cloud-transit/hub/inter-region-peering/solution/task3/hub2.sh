#!/bin/sh
# Task 3, the us-west-2 end: 40 ms on every packet hub2 sends back, so both directions wait
tc qdisc replace dev eth2 root netem delay 40ms
