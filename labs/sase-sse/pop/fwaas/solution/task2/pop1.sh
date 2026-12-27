# Task 2: the PoP's firewall, one policy per site, keyed by the tunnel a packet arrives in
nft -f - <<'NFT'
table inet fwaas
delete table inet fwaas
table inet fwaas {
  counter br1_allowed { }
  counter br1_denied { }
  counter br2_allowed { }
  counter br2_denied { }
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state established,related accept
    iifname "wg-br1" jump site_br1
    iifname "wg-br2" jump site_br2
  }
  # branch 1, the office: DNS, the web, and ping
  chain site_br1 {
    ip daddr 192.0.2.53 udp dport 53 counter name br1_allowed accept
    tcp dport { 80, 443 } counter name br1_allowed accept
    icmp type echo-request counter name br1_allowed accept
    counter name br1_denied drop
  }
  # branch 2, the shop: DNS and the web only
  chain site_br2 {
    ip daddr 192.0.2.53 udp dport 53 counter name br2_allowed accept
    tcp dport { 80, 443 } counter name br2_allowed accept
    counter name br2_denied drop
  }
}
NFT
