# r2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
nft add table inet filter
nft add chain inet filter forward '{ type filter hook forward priority 0; policy accept; }'
nft add rule inet filter forward ip saddr 192.168.1.0/24 ip daddr 192.168.2.10 tcp dport 80 counter drop
