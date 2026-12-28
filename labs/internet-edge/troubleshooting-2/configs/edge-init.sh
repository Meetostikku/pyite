# edge: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
sysctl -qw net.ipv4.conf.eth3.rp_filter=1
