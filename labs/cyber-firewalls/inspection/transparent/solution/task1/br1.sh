# A bump-in-the-wire firewall: nftables' bridge family filters frames crossing br0, with conntrack, and
# br1 still has no address. srv1 offers only HTTP, HTTPS and SSH through it.
cat > /etc/br1.nft <<'NFT'
table bridge br1
delete table bridge br1
table bridge br1 {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ether type arp accept
    ct state established,related accept
    ct state invalid counter drop
    ip daddr 192.168.30.10 tcp dport { 22, 80, 443 } ct state new accept
    ip saddr 192.168.30.10 ct state new accept
    icmp type { echo-request, destination-unreachable, time-exceeded } accept
    counter
  }
}
NFT
nft -f /etc/br1.nft
