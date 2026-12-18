# Drop packets conntrack can't place in any connection, first, and count them
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid counter drop
    ct state established,related accept
    iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
    iifname "eth1" oifname "eth3" icmp type echo-request accept
  }
}
NFT
