# fw1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip route del default dev eth0 2>/dev/null || true
sysctl -qw net.netfilter.nf_conntrack_tcp_loose=0
nft add table ip stateful
nft add chain ip stateful forward '{ type filter hook forward priority 0; policy accept; }'
nft add rule ip stateful forward ip daddr 192.168.2.10 tcp dport 80 ct state established,related counter accept
nft add rule ip stateful forward ip daddr 192.168.2.10 tcp dport 80 tcp flags syn / fin,syn,rst,ack ct state new counter accept
nft add rule ip stateful forward ip daddr 192.168.2.10 tcp dport 80 counter drop
