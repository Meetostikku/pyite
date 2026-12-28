#!/bin/sh
# Task 1: keep a few VXLAN packets, then (after cp's switch to Geneve) a few Geneve packets, between the racks.
# The Geneve capture waits for the switch in the background: an FRR node's solution must end within 120 s.
# Safe to re-apply: captures already holding packets are kept (the tunnel may be gone by now).
v=$(tcpdump -nr /root/vxlan.pcap 2>/dev/null | wc -l); g=$(tcpdump -nr /root/geneve.pcap 2>/dev/null | wc -l)
[ "$v" -gt 0 ] && [ "$g" -gt 0 ] && exit 0
timeout 30 tcpdump -ni eth1 -c 4 -w /root/vxlan.pcap 'udp port 8472' >/dev/null 2>&1 || true
setsid nohup timeout 600 tcpdump -ni eth1 -c 4 -w /root/geneve.pcap 'udp port 6081' >/dev/null 2>&1 </dev/null &
