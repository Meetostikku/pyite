# Task 2: static NAT for srv, 203.0.113.20 <-> 192.168.1.20, both directions.
nft list table ip edge >/dev/null 2>&1 || nft add table ip edge
nft list chain ip edge prerouting >/dev/null 2>&1 || \
  nft add chain ip edge prerouting '{ type nat hook prerouting priority dstnat; }'
nft list chain ip edge prerouting | grep -q 'dnat to 192.168.1.20$' || \
  nft add rule ip edge prerouting iifname eth2 ip daddr 203.0.113.20 dnat to 192.168.1.20
nft list chain ip edge postrouting >/dev/null 2>&1 || \
  nft add chain ip edge postrouting '{ type nat hook postrouting priority srcnat; }'
# insert, not add: the first matching rule wins, so srv's rule must sit above the PAT rule
nft list chain ip edge postrouting | grep -q 'snat to 203.0.113.20$' || \
  nft insert rule ip edge postrouting oifname eth2 ip saddr 192.168.1.20 snat to 203.0.113.20
