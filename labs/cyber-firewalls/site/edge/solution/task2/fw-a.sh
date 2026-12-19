# Task 2: egress filtering: only the DMZ's DNS server and web proxy reach the Internet, from 192.0.2.1
cat > /etc/fw/site.d/20-egress.nft <<'NFT'
# The DMZ's way out: dns1 for DNS, proxy1 for the web. Nothing else leaves the site.
table inet site {
  chain dmz_to_outside {
    ip saddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 172.16.20.12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::12 tcp dport { 80, 443 } accept
  }
}
table ip site_nat {
  chain postrouting {
    oifname "eth1" ip saddr 172.16.20.0/24 snat to 192.0.2.1
  }
}
NFT
nft -f /etc/fw/site.nft
