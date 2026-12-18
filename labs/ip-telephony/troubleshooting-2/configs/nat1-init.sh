#!/bin/sh
# nat1: the branch router. Everything from the branch LAN leaves with nat1's own address (masquerade).
nft -f - <<'NFT'
table ip nat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" ip saddr 192.168.1.0/24 masquerade
  }
}
NFT
