#!/bin/sh
# Task 5: on leaf2's port toward the users' LAN, both pods' attempts on TCP port 8080 after the policy.
timeout 25 tcpdump -ni eth3 -w /root/egress-after.pcap 'tcp port 8080' >/dev/null 2>&1 || true
