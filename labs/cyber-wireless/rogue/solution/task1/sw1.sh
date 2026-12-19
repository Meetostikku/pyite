#!/bin/sh
# Task 1 (sw1): record the MAC addresses currently on the LAN as the known-good list.
mkdir -p /root/wids
# Make sure the table is populated, then save the learned MACs.
bridge fdb show | awk '/dev eth[0-9]/ && $0 !~ /permanent/ {print $1}' | sort -u > /root/wids/lan-known.txt
echo "known LAN devices:"; cat /root/wids/lan-known.txt
