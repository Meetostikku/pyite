# The egress rule: what may leave by the broadband. The SaaS class (ct mark 0x20) and the guests; anything
# else from the company's LANs that is routed to eth3 by mistake is counted and dropped. Guests may leave only
# by the broadband, and may reach br1 itself only on their own gateway address.
nft -f - <<'NFT'
table inet egress
delete table inet egress
table inet egress {
  chain out {
    type filter hook forward priority filter; policy accept;
    iifname "eth6" oifname "eth3" accept
    iifname "eth6" counter drop
    oifname "eth3" ct mark 0x20 accept
    oifname "eth3" iifname { "eth1", "eth5" } counter drop
  }
  chain guest_in {
    type filter hook input priority filter; policy accept;
    iifname "eth6" ip daddr != 10.1.2.1 counter drop
  }
}
NFT
true
