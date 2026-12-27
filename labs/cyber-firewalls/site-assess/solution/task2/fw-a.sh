# Task 2: the edge, back to the plan: the DMZ's way out and the IPS for both IP versions (the same files on fw-a and fw-b)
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
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    iifname "eth1" oifname "eth2" queue num 0
    iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from admin1, the jump host, only
table inet site {
  chain input {
    iifname "eth3" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth3" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
}
NFT
nft -f /etc/fw/site.nft
