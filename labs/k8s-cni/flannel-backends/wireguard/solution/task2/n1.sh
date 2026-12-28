#!/usr/bin/env bash
# Task 2: capture a ping from n1's hop pod to n2's on n1's eth1, everything to or from n2 but TCP.
set -euo pipefail
for _ in $(seq 1 120); do pgrep -f "pyite-repod wireguard" >/dev/null || break; sleep 2; done
wg_pod() { ip route get "$(hop-ip n2)" 2>/dev/null | grep -q 'dev flannel-wg'; }
mtu() { nsenter --net="$(podns hop 2>/dev/null)" ip -o link show eth0 2>/dev/null | grep -o 'mtu [0-9]*'; }
[ "$(mtu)" != "mtu 1500" ] || pyite-repod wireguard </dev/null >/dev/null
for _ in $(seq 1 60); do wg_pod && [ "$(mtu)" != "mtu 1500" ] && break; sleep 2; done
ip2=$(hop-ip n2)
for _ in 1 2 3; do
  timeout 20 tcpdump -ni eth1 -c 4 -w /root/wg.pcap host 192.168.10.11 and not tcp </dev/null >/dev/null 2>&1 &
  sleep 1
  nsenter --net="$(podns hop)" ping -c 2 -W 2 "$ip2" </dev/null >/dev/null 2>&1 || true
  wait || true
  [ "$(tcpdump -nr /root/wg.pcap udp port 51820 2>/dev/null | wc -l)" -ge 2 ] && break
done
