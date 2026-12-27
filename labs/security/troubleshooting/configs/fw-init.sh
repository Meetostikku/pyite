# fw: the zone firewall between the staff LAN and the server network, rewritten last night
ip route del default dev eth0
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
nft -f - <<'NFT'
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid counter drop
    iifname "eth1" oifname "eth2" ip daddr 192.168.20.10 tcp dport { 80, 443 } ct state new counter accept
    iifname "eth1" oifname "eth2" icmp type echo-request ct state new counter accept
    counter log prefix "fw-drop " group 1
  }
}
NFT
