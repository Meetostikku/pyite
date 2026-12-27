#!/bin/sh
# Task 1: keep four plain ICMP packets between the racks.
# Safe to re-apply: a capture already holding pod-to-pod pings is kept.
[ "$(tcpdump -nr /root/plain.pcap 'icmp and src net 10.42.0.0/16' 2>/dev/null | wc -l)" -gt 0 ] && exit 0
timeout 30 tcpdump -ni eth1 -c 4 -w /root/plain.pcap icmp >/dev/null 2>&1 || true
