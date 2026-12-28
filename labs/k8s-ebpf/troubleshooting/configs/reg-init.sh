# reg: interface and bridge settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip addr add 192.168.10.5/24 dev eth1
