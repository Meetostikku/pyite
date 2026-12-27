#!/usr/bin/env bash
# Task 2: capture two of the largest pings that fit vxlan's 1450-byte pod MTU, n1's hop to n3's, on n1's eth1.
set -euo pipefail
for _ in $(seq 1 60); do podns hop >/dev/null 2>&1 && [ -n "$(hop-ip n3)" ] && break; sleep 2; done
ip3=$(hop-ip n3)
for _ in 1 2 3; do
  timeout 20 tcpdump -ni eth1 -c 4 -w /root/vxlan.pcap udp port 8472 </dev/null >/dev/null 2>&1 &
  sleep 1
  nsenter --net="$(podns hop)" ping -M do -s 1422 -c 2 -W 2 "$ip3" </dev/null >/dev/null 2>&1 || true
  wait || true
  out=$(tcpdump -enr /root/vxlan.pcap 2>/dev/null || true)
  case $out in *'length 1514'*) exit 0 ;; esac
done
echo "task2: no 1514-byte VXLAN frame on eth1 after three tries" >&2
exit 1
