#!/usr/bin/env bash
# Task 3: tcp_sendmsg's latency histogram while n1 sends (the workbook runs iperf3 -R from lab; this solution
# sends from n1 to its own iperf3 server).
set -euo pipefail
bpftrace /root/bt/sendmsg_lat.bt >/root/ebpf/lat.txt 2>&1 &
for _ in $(seq 1 30); do grep -qE "Attach(ing|ed) " /root/ebpf/lat.txt 2>/dev/null && break; sleep 1; done
iperf3 -c 192.168.10.10 -b 20M -t 5 >/dev/null 2>&1 || true
wait || true
