# edge: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0
nft add table ip edge
nft add chain ip edge prerouting '{ type nat hook prerouting priority dstnat; }'
nft add chain ip edge postrouting '{ type nat hook postrouting priority srcnat; }'
nft add rule ip edge prerouting iifname eth2 ip daddr 203.0.113.20 dnat to 192.168.2.20
nft add rule ip edge postrouting oifname eth2 ip saddr 192.168.0.0/16 snat to 203.0.113.2
nft add rule ip edge postrouting oifname eth2 ip saddr 192.168.2.20 snat to 203.0.113.20
