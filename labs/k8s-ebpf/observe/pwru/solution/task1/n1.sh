#!/usr/bin/env bash
# Task 1: trace lab's connection to TCP 8081 with pwru (--output-caller adds the caller column), keep the trace
# in /root/ebpf/pwru-8081.txt, and write the drop reason and the caller from its kfree_skb_reason line, as the
# workbook does by reading it. lab's task1/lab.sh keeps opening the connection while pwru attaches.
set -euo pipefail
f=/root/ebpf/pwru-8081.txt
rm -f "$f"
timeout 120 pwru --output-tuple --output-caller 'src host 192.168.10.20 and tcp dst port 8081' >"$f" 2>&1 </dev/null &
pid=$!
for _ in $(seq 1 110); do grep -qE '\((tcp|icmp)\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" 2>/dev/null && break; sleep 1; done
sleep 1
kill -INT $pid 2>/dev/null || true
wait || true
ns=$(stat -L -c %i /proc/self/ns/net)   # n1's own network namespace, pwru's NETNS column
l=$({ grep -E '\(tcp\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" || true; } | awk -v ns="$ns" '$4 == ns' | sed -n 1p)
echo "$l" | grep -oE 'SKB_DROP_REASON_[A-Z_]+' >/root/ebpf/drop-reason-8081 || true
echo "$l" | awk '{print $NF}' | sed 's/\[.*//' >/root/ebpf/drop-caller-8081
