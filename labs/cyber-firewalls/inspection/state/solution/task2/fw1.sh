# At most 8 open HTTPS connections to web per inside source address; the 9th is refused with a reset.
cat > /etc/fw1/limits.nft <<'NFT'
table inet fw1_limits
delete table inet fw1_limits
table inet fw1_limits {
  set https_per_source {
    type ipv4_addr
    flags dynamic
  }
  chain forward {
    type filter hook forward priority filter - 5; policy accept;
    iifname "eth1" ip daddr 192.168.20.10 tcp dport 443 ct state new add @https_per_source { ip saddr ct count over 8 } counter reject with tcp reset
  }
}
NFT
nft -f /etc/fw1/limits.nft
