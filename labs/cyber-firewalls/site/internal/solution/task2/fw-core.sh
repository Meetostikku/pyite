# Task 2: management: admin1 alone reaches tcp/22 on the firewalls and servers; nothing else leaves the mgmt zone
cat > /etc/fw/core.d/20-mgmt.nft <<'NFT'
# admin1 (the jump host) manages everything over tcp/22; the rest of the mgmt zone gets nothing
table inet core {
  chain input {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 accept
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }
  chain forward {
    iifname "eth6" ip saddr 10.9.10.10 tcp dport 22 jump admin_ssh
    iifname "eth6" ip6 saddr 2001:db8:1:910::10 tcp dport 22 jump admin_ssh
  }
  chain admin_ssh {
    ip daddr { 10.0.0.1, 10.0.0.2, 10.0.0.3, 172.16.20.10, 172.16.20.11, 172.16.20.12, 10.2.10.10, 10.2.20.10, 10.9.20.10 } accept
    ip6 daddr { 2001:db8:1::1, 2001:db8:1::2, 2001:db8:1::3, 2001:db8:1:20::10, 2001:db8:1:20::11, 2001:db8:1:20::12,
                2001:db8:1:210::10, 2001:db8:1:220::10, 2001:db8:1:920::10 } accept
  }
}
NFT
nft -f /etc/fw/core.nft
