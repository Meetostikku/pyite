# Default deny inbound on the broadband: only replies to what the branch started, and hq's tunnel
nft -f - <<'NFT'
table inet edge
delete table inet edge
table inet edge {
  chain in {
    type filter hook input priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" ip saddr 198.51.100.2 udp dport 51822 accept
    iifname "eth3" counter drop
  }
  chain through {
    type filter hook forward priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" counter drop
  }
}
NFT
true
