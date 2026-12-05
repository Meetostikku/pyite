# Ticket 1: NAT rules are read top to bottom and the first match wins. The shared-address rule for
# 192.168.0.0/16 sat above tick's own rule, so tick left as 203.0.113.2. Put tick's rule first.
h=$(nft -a list chain ip edge postrouting | awk '/snat to 203.0.113.20/ {print $NF}')
[ -n "$h" ] && nft delete rule ip edge postrouting handle "$h"
nft insert rule ip edge postrouting oifname eth2 ip saddr 192.168.2.20 snat to 203.0.113.20
conntrack -D -s 192.168.2.20 >/dev/null 2>&1 || true
