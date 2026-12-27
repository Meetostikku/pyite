# Task 3: port forward. TCP 8080 on edge's public address goes to pc1's web server on port 80.
nft list table ip edge >/dev/null 2>&1 || nft add table ip edge
nft list chain ip edge prerouting >/dev/null 2>&1 || \
  nft add chain ip edge prerouting '{ type nat hook prerouting priority dstnat; }'
nft list chain ip edge prerouting | grep -q 'dnat to 192.168.1.10:80$' || \
  nft add rule ip edge prerouting iifname eth2 ip daddr 203.0.113.2 tcp dport 8080 dnat to 192.168.1.10:80
