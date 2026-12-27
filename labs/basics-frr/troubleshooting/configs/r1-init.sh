# r1: interface settings, run once at deploy (labctl removes this script from the node afterwards, #1854)
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
