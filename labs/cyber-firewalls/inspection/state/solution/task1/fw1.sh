# Drop and count what conntrack calls invalid, in a chain of its own that runs before the policy chain
# (priority filter - 10). Loaded as one file, so it is safe to apply twice.
cat > /etc/fw1/sanity.nft <<'NFT'
table inet fw1_sanity
delete table inet fw1_sanity
table inet fw1_sanity {
  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    ct state invalid counter drop
  }
}
NFT
nft -f /etc/fw1/sanity.nft
