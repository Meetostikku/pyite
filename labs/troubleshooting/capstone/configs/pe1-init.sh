# pe1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip link set eth3 mtu 1500
ip link add gre1 type gre local 10.255.0.1 remote 10.255.0.4 ttl 64
ip addr add 10.0.10.0/31 dev gre1
ip link set gre1 mtu 1476 up
nft add table ip filter
nft add chain ip filter forward '{ type filter hook forward priority 0; policy accept; }'
nft add rule ip filter forward icmp type destination-unreachable icmp code frag-needed counter drop
nft add chain ip filter output '{ type filter hook output priority 0; policy accept; }'
nft add rule ip filter output icmp type destination-unreachable icmp code frag-needed counter drop
