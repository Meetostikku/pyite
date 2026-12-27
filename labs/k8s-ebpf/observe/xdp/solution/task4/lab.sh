#!/usr/bin/env bash
# Task 4: a few UDP 9999 datagrams a second for a minute, in the background, so task4/n1.sh (applied after this
# file) has drops to trace once pwru is listening. The XDP program drops each one.
setsid nohup python3 -c 'import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
for _ in range(60):
    [s.sendto(b"x" * 100, ("192.168.10.10", 9999)) for _ in range(3)]
    time.sleep(1)' >/dev/null 2>&1 </dev/null &
