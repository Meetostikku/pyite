# reg: interface and bridge settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip addr add 192.168.1.5/24 dev eth1
ip route add 192.168.0.0/16 via 192.168.1.1
