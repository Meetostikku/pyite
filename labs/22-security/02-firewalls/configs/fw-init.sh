# fw's starting firewall: source NAT for the inside, and a STATELESS forward filter that guesses at
# return traffic by its source port. The workbook replaces it step by step.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
cat > /etc/fw.nft <<'NFT'
table ip fw_nat
delete table ip fw_nat
table ip fw_nat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth3" masquerade
  }
}
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
    iifname "eth3" oifname "eth1" tcp sport { 80, 443 } accept
    iifname "eth1" oifname "eth3" icmp type echo-request accept
    iifname "eth3" oifname "eth1" icmp type echo-reply accept
  }
}
NFT
nft -f /etc/fw.nft
