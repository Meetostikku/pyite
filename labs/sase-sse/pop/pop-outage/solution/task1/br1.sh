# Task 1: fail open for one class only: the SaaS application leaves by the branch's own broadband whenever the PoP is gone
nft -f - <<'NFT'
table ip branch
delete table ip branch
table ip branch {
  # the class that fails open: the SaaS application, and the DNS server the branch needs to find it
  set fail_open { type ipv4_addr; elements = { 192.0.2.16, 192.0.2.53 } }
  chain prerouting {
    type filter hook prerouting priority mangle; policy accept;
    iifname "eth1" ip daddr @fail_open meta mark set 0x10
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" ip saddr 10.1.0.0/24 masquerade
  }
}
NFT
# table 10: the branch's own way out, its broadband
ip route replace default via 203.0.113.1 table 10
pkill -f 'pop-watch ' 2>/dev/null; sleep 0.2
setsid pop-watch 10.250.1.2 0x10 10 </dev/null >/var/log/pop-watch.log 2>&1 &
