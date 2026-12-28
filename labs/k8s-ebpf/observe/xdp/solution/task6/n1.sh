#!/usr/bin/env bash
# Task 6: trace a UDP 9999 datagram under generic XDP with pwru into /root/ebpf/pwru-generic.txt, and write the
# reason from n1's kfree_skb_reason line. On Linux 6.8 do_xdp_generic frees it with plain kfree_skb(), so the
# reason is SKB_DROP_REASON_NOT_SPECIFIED.
set -euo pipefail
f=/root/ebpf/pwru-generic.txt
rm -f "$f"
timeout 120 pwru --output-tuple 'udp dst port 9999' >"$f" 2>&1 </dev/null &
pid=$!
for _ in $(seq 1 110); do grep -qE '9999\(udp\) kfree_skb_reason\(' "$f" 2>/dev/null && break; sleep 1; done
sleep 2
kill -INT $pid 2>/dev/null || true
wait || true
ns=$(stat -L -c %i /proc/self/ns/net)   # n1's own network namespace, pwru's NETNS column
{ grep -E '9999\(udp\) kfree_skb_reason\(SKB_DROP_REASON_' "$f" || true; } | awk -v ns="$ns" '$4 == ns' | sed -n 1p | grep -oE 'SKB_DROP_REASON_[A-Z_]+' >/root/ebpf/xdp-generic-reason || true
