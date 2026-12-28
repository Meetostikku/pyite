# Task 3: source NAT on the NVA for traffic between the spokes: the destination answers this NVA's own address,
# so the reply comes back to the NVA that saw the request, whichever next hop the fabric picked for it
nft -f - <<'NFT'
table ip nvanat
delete table ip nvanat
table ip nvanat {
  chain post {
    type nat hook postrouting priority srcnat; policy accept;
    ip saddr { 10.31.0.0/16, 10.32.0.0/16 } ip daddr { 10.31.0.0/16, 10.32.0.0/16 } counter masquerade
  }
}
NFT
