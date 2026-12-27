# nat3: br3's home router. It hides br3 behind its one public address (source NAT, "masquerade"),
# so nothing on the Internet can open a connection to br3: only replies to br3's own packets get in.
ip route del default dev eth0 2>/dev/null || true
nft add table ip nat
nft 'add chain ip nat postrouting { type nat hook postrouting priority 100 ; }'
nft add rule ip nat postrouting oifname eth1 masquerade
