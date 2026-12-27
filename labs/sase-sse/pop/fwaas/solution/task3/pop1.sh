# Task 3: intercept web traffic from every branch tunnel, so branch 1 needs no proxy setting either
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname { "wg-br1", "wg-br2" } tcp dport 80 redirect to :3129
    iifname { "wg-br1", "wg-br2" } tcp dport 443 redirect to :3130
  }
}
NFT
