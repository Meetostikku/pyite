# Task 1: a named set of the attacker's C2 addresses, and a rule at the top of the forward chain that
# counts, logs (NFLOG group 1, so ulogd and siem see it) and drops every packet sent to one of them.
nft list set inet fw c2 >/dev/null 2>&1 || nft add set inet fw c2 '{ type ipv4_addr; comment "IR-1: attacker C2"; }'
nft add element inet fw c2 '{ 203.0.113.99 }'
nft -a list chain inet fw forward | grep -q '@c2' ||
  nft insert rule inet fw forward ip daddr @c2 counter log group 1 prefix '"IR-1 c2 "' drop
