#!/usr/bin/env bash
# Task 4: trace UDP 9999 with pwru while the program runs in native mode, into /root/ebpf/pwru-native.txt.
set -euo pipefail
f=/root/ebpf/pwru-native.txt
rm -f "$f"
timeout 120 pwru --output-tuple --output-caller 'udp dst port 9999' >"$f" 2>&1 </dev/null &
pid=$!
ns=$(stat -L -c %i /proc/self/ns/net)   # n1's own network namespace, pwru's NETNS column
for _ in $(seq 1 110); do
  grep -E '9999\(udp\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" 2>/dev/null | awk -v ns="$ns" '$4 == ns' | grep -q . && break
  sleep 1
done
sleep 2
kill -INT $pid 2>/dev/null || true
wait || true
