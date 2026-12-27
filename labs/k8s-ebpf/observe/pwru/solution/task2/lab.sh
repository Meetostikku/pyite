#!/usr/bin/env bash
# Task 2: ping n1 from an address n1 would route back out of another interface (its default route, eth0), once a
# second for two and a half minutes in the background, so task2/n1.sh's pwru (applied after this file) has a packet to trace.
ip addr replace 10.99.0.1/32 dev eth1
setsid nohup ping -c 150 -i 1 -W1 -I 10.99.0.1 192.168.10.10 >/dev/null 2>&1 </dev/null &
