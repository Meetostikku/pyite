# Task 1: guest-in, stateless. The base chain's policy is accept, so the list ends in an explicit drop.
nft list table inet acl >/dev/null 2>&1 || nft add table inet acl
nft list chain inet acl forward >/dev/null 2>&1 || \
  nft add chain inet acl forward '{ type filter hook forward priority filter; policy accept; }'
nft list chain inet acl guest-in >/dev/null 2>&1 || nft add chain inet acl guest-in
nft flush chain inet acl guest-in
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 80 accept comment '"entry 10"'
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 443 accept comment '"entry 20"'
nft add rule inet acl guest-in counter drop comment '"entry 1000"'
nft list chain inet acl forward | grep -q 'jump guest-in' || \
  nft add rule inet acl forward iifname eth3 jump guest-in
