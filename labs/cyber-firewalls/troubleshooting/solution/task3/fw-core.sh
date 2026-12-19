# Ticket 3: the partner pair in fw-core's inet table, for IPv4 and IPv6; the ip-only table and the blanket
# accept go. (The pair rule lived only in table ip partner, so IPv6 met just "iifname eth3 accept".)
cat > /etc/fw/core.d/40-partner.nft <<'NFT'
# The partner link (eth3): the partner's network reaches app1's interface on tcp/8080, nothing else
table inet core {
  chain forward {
    iifname "eth3" oifname "eth4" jump partner_to_app
  }
  chain partner_to_app {
    ip daddr 10.2.10.10 tcp dport 8080 accept
    ip6 daddr 2001:db8:1:210::10 tcp dport 8080 accept
  }
}
NFT
nft -f /etc/fw/core.nft
