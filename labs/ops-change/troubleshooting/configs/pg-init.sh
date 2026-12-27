# pg: interface settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip addr add 192.168.0.21/24 dev eth1
ip link set eth1 mtu 1500 up
