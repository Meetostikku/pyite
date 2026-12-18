# Strict reverse-path check: drop a packet whose source address r1 wouldn't route back out of the
# interface it came in on (spoofed), before connection tracking sees it
nft -f - <<'NFT'
table inet antispoof
delete table inet antispoof
table inet antispoof {
  chain prerouting {
    type filter hook prerouting priority raw; policy accept;
    fib saddr . iif oif missing counter drop
  }
}
NFT
