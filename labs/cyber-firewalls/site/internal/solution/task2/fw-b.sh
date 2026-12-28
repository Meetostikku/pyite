# Task 2: the edge firewalls answer management (tcp/22) from admin1 only (the same file on fw-a and fw-b)
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
