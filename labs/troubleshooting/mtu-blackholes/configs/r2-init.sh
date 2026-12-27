# r2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
ip link set eth1 mtu 1500
ip link set eth2 mtu 1400
nft add table ip6 filter
nft add chain ip6 filter output '{ type filter hook output priority 0; policy accept; }'
nft add rule ip6 filter output icmpv6 type packet-too-big counter drop
