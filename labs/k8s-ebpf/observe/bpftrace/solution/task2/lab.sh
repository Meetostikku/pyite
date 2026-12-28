#!/usr/bin/env bash
# Task 2: lose 10% of lab's outgoing packets, count TCP retransmits with retrans.bt during a 5-second upload to
# n1's iperf3 server, then take the loss away.
set -euo pipefail
tc qdisc replace dev eth1 root netem loss 10%
bpftrace /root/bt/retrans.bt >/root/ebpf/retrans.txt 2>&1 &
for _ in $(seq 1 30); do grep -qE "Attach(ing|ed) " /root/ebpf/retrans.txt 2>/dev/null && break; sleep 1; done
iperf3 -c 192.168.10.10 -b 20M -t 5 >/dev/null 2>&1 || true
wait || true
tc qdisc del dev eth1 root 2>/dev/null || true
