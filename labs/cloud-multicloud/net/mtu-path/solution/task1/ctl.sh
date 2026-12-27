#!/bin/sh
# Task 1: the largest packet that crosses the tunnels from app1 to azvm with Don't Fragment set, found with ping
# -M do on app1: 1410 bytes of data plus 28 of ICMP and IP headers = 1438
mkdir -p /root/answers && echo 1438 > /root/answers/tunnel-mtu
