#!/usr/bin/env bash
# Task 1: run drops.bt while 200 UDP datagrams to port 9997 arrive (the workbook sends them from lab; this
# solution sends them from n1 to itself, which the same nftables input rule drops).
set -euo pipefail
bpftrace /root/bt/drops.bt >/root/ebpf/drops.txt 2>&1 &
for _ in $(seq 1 30); do grep -qE "Attach(ing|ed) " /root/ebpf/drops.txt 2>/dev/null && break; sleep 1; done
sleep 1
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", 9997)) for _ in range(200)]'
wait || true
