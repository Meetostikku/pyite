#!/bin/sh
# Task 4: on spine1's link to leaf2 (client's rack), client's NodePort traffic in both directions for 25 s.
# In SNAT mode the replies come back from w1 through here; in DSR mode w2 answers client through leaf2 only.
timeout 25 tcpdump -ni eth2 -w /root/dsr.pcap 'tcp and host 192.168.20.100' >/dev/null 2>&1 || true
