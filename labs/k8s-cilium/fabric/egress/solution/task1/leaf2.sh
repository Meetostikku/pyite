#!/bin/sh
# Task 1: on leaf2's port toward the users' LAN, pay's attempts to reach the partner on TCP port 8080.
# Safe to re-apply: a capture already holding pay's attempts is kept.
[ "$(tcpdump -nr /root/egress-before.pcap 2>/dev/null | wc -l)" -gt 0 ] && exit 0
timeout 25 tcpdump -ni eth3 -w /root/egress-before.pcap 'tcp port 8080' >/dev/null 2>&1 || true
