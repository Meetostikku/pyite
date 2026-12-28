# Task 2: from-servers, stateless: TCP with ACK or RST, ping replies, nothing else.
nft list chain inet acl from-servers >/dev/null 2>&1 || nft add chain inet acl from-servers
nft flush chain inet acl from-servers
nft add rule inet acl from-servers 'tcp flags & (ack | rst) != 0 accept' comment '"entry 10"'
nft add rule inet acl from-servers icmp type echo-reply accept comment '"entry 20"'
nft add rule inet acl from-servers counter drop comment '"entry 1000"'
nft list chain inet acl forward | grep -q 'jump from-servers' || \
  nft add rule inet acl forward iifname eth2 jump from-servers
