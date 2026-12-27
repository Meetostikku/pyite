#!/usr/bin/env bash
# Task 2: the two test flows, 1000 datagrams each to UDP 9999 (XDP drops it) and UDP 9998 (nftables drops it).
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", p)) for p in (9999, 9998) for _ in range(1000)]'
