#!/usr/bin/env bash
# Task 3: trace client's request to Service web through Cilium's tc programs and keep the first program pwru
# names (--filter-trace-tc adds a line for each tc program the packet runs).
set -euo pipefail
ip=$(kubectl -n web get pod client -o jsonpath='{.status.podIP}')
rm -f /root/ebpf/pwru-tc.txt
timeout 120 pwru --filter-trace-tc --filter-track-skb --output-tuple "host $ip and tcp port 8080" >/root/ebpf/pwru-tc.txt 2>&1 &
pid=$!
# pwru attaches to every tc program and about 1,600 kernel functions first, which took 24 s in one run; send the
# request only once it says it is listening
for _ in $(seq 1 100); do grep -q "Listening for events" /root/ebpf/pwru-tc.txt 2>/dev/null && break; sleep 1; done
kubectl -n web exec client -- wget -qO- -T 3 http://web.web/ >/dev/null 2>&1 || true
sleep 3
kill -INT $pid 2>/dev/null || true
wait || true
{ grep -oE 'cil_[a-z_]+' /root/ebpf/pwru-tc.txt || true; } | sed -n 1p >/root/ebpf/first-tc-prog   # sed reads it all: no SIGPIPE under pipefail
