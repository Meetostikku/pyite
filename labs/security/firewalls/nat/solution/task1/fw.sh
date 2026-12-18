# Publish web: fw's public address, TCP 80, goes to web (DNAT); the filter allows the translated flow
nft -f - <<'NFT'
table ip fw_nat
delete table ip fw_nat
table ip fw_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 80 dnat to 192.168.2.10
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" masquerade
  }
}
NFT
nft add chain inet fw outside_to_dmz
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add element inet fw zones '{ "eth3" . "eth2" : jump outside_to_dmz }'
