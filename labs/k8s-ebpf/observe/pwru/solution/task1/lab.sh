#!/usr/bin/env bash
# Task 1: open TCP 8081 on n1 from lab, about once a second for at least two and a half minutes, in the background:
# task1/n1.sh runs after this file and needs a SYN to trace once pwru is listening. nftables' rule web-8081 on n1 drops each one.
setsid nohup sh -c 'for i in $(seq 150); do nc -z -w1 192.168.10.10 8081; sleep 1; done' >/dev/null 2>&1 </dev/null &
