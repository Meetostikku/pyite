# Task 2: the host firewall template that drops ICMP "destination unreachable", then a packet too big for hq's
# tunnel to br1: hq's fragmentation-needed answer is dropped by the firewall
nft add table inet hostfw
nft 'add chain inet hostfw input { type filter hook input priority filter; policy accept; }'
nft list chain inet hostfw input | grep -q 'destination-unreachable' || \
  nft add rule inet hostfw input icmp type destination-unreachable counter drop
ip route flush cache
ping -M do -c2 -W1 -s 1472 10.1.0.10 >/dev/null 2>&1
true
