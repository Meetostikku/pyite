#!/bin/sh
# Task 2: capture web traffic (in VXLAN) between the racks on spine1's link to leaf1, and keep it in /root/svc.pcap.
timeout 25 tcpdump -ni eth1 -w /root/svc.pcap 'udp port 8472' >/dev/null 2>&1 || true
