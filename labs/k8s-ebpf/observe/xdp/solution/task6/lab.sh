#!/usr/bin/env bash
# Task 6: the UDP 9999 flow again, now dropped by generic XDP: 1000 datagrams at once (Task 3's check counts them
# in the new map), then a few a second for a minute in the background, so task6/n1.sh's pwru has drops to trace.
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", 9999)) for _ in range(1000)]'
setsid nohup python3 -c 'import socket, time
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
for _ in range(60):
    [s.sendto(b"x" * 100, ("192.168.10.10", 9999)) for _ in range(3)]
    time.sleep(1)' >/dev/null 2>&1 </dev/null &
