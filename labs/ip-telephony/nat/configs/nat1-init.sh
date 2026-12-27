# nat1: alice's home router. Like most home routers it hides the home LAN behind its one public
# address (masquerade, with a random outside port per new flow) and lets in only replies.
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
nft -f - <<'NFT'
table ip home
delete table ip home
table ip home {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" ip saddr 192.168.1.0/24 masquerade random
  }
  chain input {
    type filter hook input priority filter; policy accept;
    iifname "eth2" ct state new counter drop comment "new from outside to nat1: dropped"
  }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "eth1" oifname "eth2" accept
    counter drop comment "new from outside to the home LAN: dropped"
  }
}
NFT
