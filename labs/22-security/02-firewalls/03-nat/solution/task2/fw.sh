# Admins on the Internet reach web's SSH on fw's port 2222, only from inet's address
nft -f - <<'NFT'
table ip fw_nat
delete table ip fw_nat
table ip fw_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 80 dnat to 192.168.2.10
    iifname "eth3" ip daddr 203.0.113.1 tcp dport 2222 dnat to 192.168.2.10:22
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" masquerade
  }
}
NFT
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add rule inet fw outside_to_dmz ip saddr 203.0.113.10 ip daddr 192.168.2.10 tcp dport 22 ct status dnat accept
