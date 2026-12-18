# Replace the stateless guess with connection tracking (one atomic load: safe to apply twice)
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
    iifname "eth1" oifname "eth3" icmp type echo-request accept
  }
}
NFT
# A new rule set doesn't touch connections conntrack already knows: forget the ones inet opened toward pc1
conntrack -D -s 203.0.113.10 -d 192.168.1.10 >/dev/null 2>&1 || true
