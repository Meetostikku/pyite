# Local breakout: the SaaS class's table now sends it straight out of br1's broadband, and what leaves
# that way from the branch's LANs gets br1's own public address (source NAT, masquerade)
ip route replace default via 203.0.113.1 dev eth3 table 200
nft -f - <<'NFT'
table ip breakout {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
  }
}
NFT
nft list chain ip breakout post | grep -q masquerade || \
  nft add rule ip breakout post oifname "eth3" ip saddr 10.1.0.0/16 counter masquerade
true
