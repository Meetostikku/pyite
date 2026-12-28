# leaf1: interface and bridge settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link add br0 type bridge stp_state 0
ip link set eth2 master br0
ip link set eth3 master br0
ip link set eth4 master br0
ip link set br0 up
