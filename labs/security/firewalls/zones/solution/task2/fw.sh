# Default deny for the firewall itself: only the inside zone may ping it or open SSH on it
nft -f - <<'NFT'
table inet fw_local
delete table inet fw_local
table inet fw_local {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    iifname "eth1" icmp type echo-request accept
    iifname "eth1" tcp dport 22 accept
  }
}
NFT
