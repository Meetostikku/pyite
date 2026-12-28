#!/usr/bin/env bash
# Task 2: trace the ping from 10.99.0.1 with pwru into /root/ebpf/pwru-rp.txt, and write the drop reason from its
# kfree_skb_reason line: strict reverse-path filtering on eth1 drops it (SKB_DROP_REASON_IP_RPFILTER).
set -euo pipefail
f=/root/ebpf/pwru-rp.txt
rm -f "$f"
timeout 120 pwru --output-tuple 'src host 10.99.0.1' >"$f" 2>&1 </dev/null &
pid=$!
for _ in $(seq 1 110); do grep -qE '\((tcp|icmp)\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" 2>/dev/null && break; sleep 1; done
sleep 1
kill -INT $pid 2>/dev/null || true
wait || true
ns=$(stat -L -c %i /proc/self/ns/net)   # n1's own network namespace, pwru's NETNS column
{ grep -E '\(icmp\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" || true; } | awk -v ns="$ns" '$4 == ns' | sed -n 1p | grep -oE 'SKB_DROP_REASON_[A-Z_]+' >/root/ebpf/drop-reason-rp || true
