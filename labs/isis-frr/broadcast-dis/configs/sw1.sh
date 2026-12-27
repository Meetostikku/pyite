ip link add name br0 type bridge stp_state 0
ip link set eth1 master br0
ip link set eth2 master br0
ip link set eth3 master br0
ip link set br0 up
