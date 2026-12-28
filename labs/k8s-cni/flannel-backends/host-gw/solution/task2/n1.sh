#!/usr/bin/env bash
# Task 2: capture two of the largest pings that fit host-gw's 1500-byte pod MTU, n1's hop to n2's, on n1's eth1.
set -euo pipefail
# Task 1's hop pods first: wait for its background job, or make them again here
for _ in $(seq 1 120); do pgrep -f "pyite-repod host-gw" >/dev/null || break; sleep 2; done
mtu() { nsenter --net="$(podns hop 2>/dev/null)" ip -o link show eth0 2>/dev/null | grep -o 'mtu [0-9]*'; }
[ "$(mtu)" = "mtu 1500" ] || pyite-repod host-gw </dev/null >/dev/null
for _ in $(seq 1 60); do [ "$(mtu)" = "mtu 1500" ] && [ -n "$(hop-ip n2)" ] && break; sleep 2; done
ip2=$(hop-ip n2)
for _ in 1 2 3; do
  timeout 20 tcpdump -ni eth1 -c 4 -w /root/hostgw.pcap icmp </dev/null >/dev/null 2>&1 &
  sleep 1
  nsenter --net="$(podns hop)" ping -M do -s 1472 -c 2 -W 2 "$ip2" </dev/null >/dev/null 2>&1 || true
  wait || true
  tcpdump -enr /root/hostgw.pcap 2>/dev/null | grep -q 'length 1514: 10[.]42[.]0[.]' && break
done
