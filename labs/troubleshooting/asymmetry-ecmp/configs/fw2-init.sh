# fw2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
nft add table ip filter
nft add chain ip filter forward '{ type filter hook forward priority 0; policy accept; }'
nft add rule ip filter forward ip daddr 192.168.3.10 tcp dport 80 counter drop
