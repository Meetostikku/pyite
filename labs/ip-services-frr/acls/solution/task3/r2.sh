# Task 3: stateful filter on r2. From the server room, only packets that belong to a
# connection r2 has already seen (or are related to one, like an ICMP error) may pass.
nft list table inet guard >/dev/null 2>&1 || nft add table inet guard
nft list chain inet guard forward >/dev/null 2>&1 || \
  nft add chain inet guard forward '{ type filter hook forward priority filter; policy accept; }'
nft list chain inet guard forward | grep -q 'ct state established,related accept' || \
  nft add rule inet guard forward iifname eth2 ct state established,related accept
nft list chain inet guard forward | grep -q 'iifname "eth2" counter' || \
  nft add rule inet guard forward iifname eth2 counter drop
