# The home router: one public address (192.0.2.2) shared by everything behind it, the way a
# broadband router does it. nftables masquerade rewrites the source address and, where needed, the
# source port of every packet leaving through eth2 (source NAT with port translation).
ip route del default dev eth0 2>/dev/null
cat > /etc/nftables-home.nft <<'NFT'
table ip home {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" masquerade
  }
}
NFT
nft -f /etc/nftables-home.nft
