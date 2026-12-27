# r2: police echo requests addressed to r2 itself, with a class of their own for the operations network
nft delete table inet copp 2>/dev/null
nft -f - <<'NFT'
table inet copp {
  chain input {
    type filter hook input priority 0; policy accept;
    ip saddr 192.168.10.0/24 icmp type echo-request counter accept comment "operations network: own class"
    icmp type echo-request limit rate 20/second burst 20 packets counter accept comment "everyone else: 20 a second"
    icmp type echo-request counter drop comment "over the limit"
  }
}
NFT
