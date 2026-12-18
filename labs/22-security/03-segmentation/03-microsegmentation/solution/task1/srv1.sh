# srv1's own firewall: it decides who may talk to it, whatever the network lets through
nft -f - <<'NFT'
table inet host
delete table inet host
table inet host {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    ip saddr 192.168.10.0/24 tcp dport { 22, 80, 443 } accept
    ip saddr 192.168.30.10 udp dport 53 accept
    icmp type echo-request accept
  }
}
NFT
