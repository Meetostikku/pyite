# r2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
tc qdisc replace dev eth1 root netem delay 25ms rate 20mbit limit 400
