# Task 2: the internet reaches the shop only through waf
sed -i '/outside to shop (from before the WAF)/d' /etc/nftables.d/fw1.nft
nft -f /etc/nftables.d/fw1.nft
