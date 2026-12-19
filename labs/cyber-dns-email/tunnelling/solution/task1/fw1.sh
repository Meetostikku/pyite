# Only the office resolver may send DNS to the internet. Any other office host that tries to talk DNS
# straight out (bypassing the resolver) is dropped, and the counter shows how often it happened.
nft -f - <<'NFT'
table inet eg
delete table inet eg
table inet eg {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    oifname != "eth2" accept
    ip saddr 192.168.50.2 udp dport 53 accept
    ip saddr 192.168.50.2 tcp dport 53 accept
    ip saddr 192.168.50.0/24 udp dport 53 counter drop comment "direct DNS from a host other than the resolver"
    ip saddr 192.168.50.0/24 tcp dport 53 counter drop comment "direct DNS from a host other than the resolver"
    ip saddr 192.168.50.0/24 counter drop comment "no general internet from the office LAN"
  }
}
NFT
