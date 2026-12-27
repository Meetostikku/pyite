# Task 1: PAT. Everything from the office LAN leaving by eth2 gets edge's public address.
nft list table ip edge >/dev/null 2>&1 || nft add table ip edge
nft list chain ip edge postrouting >/dev/null 2>&1 || \
  nft add chain ip edge postrouting '{ type nat hook postrouting priority srcnat; }'
nft list chain ip edge postrouting | grep -q 'snat to 203.0.113.2$' || \
  nft add rule ip edge postrouting oifname eth2 ip saddr 192.168.1.0/24 snat to 203.0.113.2
