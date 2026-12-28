# hub: copy (at most one a second) packets that enter and leave gre1 to netlink log group 1, where
# nhrpd listens: a packet that turns around at the hub means two spokes should talk directly
cat > /etc/nftables-dmvpn.nft <<'NFT'
table inet dmvpn {
  chain hairpin {
    type filter hook forward priority filter; policy accept;
    iifname "gre1" oifname "gre1" limit rate 1/second log group 1
  }
}
NFT
nft delete table inet dmvpn 2>/dev/null
nft -f /etc/nftables-dmvpn.nft
