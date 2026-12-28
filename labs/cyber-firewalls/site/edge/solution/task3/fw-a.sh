# Task 3: anti-spoofing: drop packets from the Internet that claim an inside, private or own source address
cat > /etc/fw/site.d/30-antispoof.nft <<'NFT'
# Ingress filtering on the outside interface, before connection tracking sees the packet
table inet site {
  set bogons4 {
    type ipv4_addr; flags interval
    elements = { 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.2.0/24, 192.168.0.0/16 }
  }
  set bogons6 {
    type ipv6_addr; flags interval
    elements = { ::1/128, 2001:db8:1::/48, fc00::/7 }
  }
  chain antispoof {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip saddr @bogons4 counter drop
    iifname "eth1" ip6 saddr @bogons6 counter drop
  }
}
NFT
nft -f /etc/fw/site.nft
