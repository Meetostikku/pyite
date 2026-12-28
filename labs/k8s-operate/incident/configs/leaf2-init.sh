# leaf2: interface and bridge settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link add br0 type bridge stp_state 0
ip link set eth2 master br0
ip link set eth4 master br0
ip link set br0 up
sh -c 'seq 1 450 | while read -r _; do vtysh -c "show ip route 198.51.100.10/32" 2>/dev/null | grep -q bgp && break; sleep 2; done; sleep 15; ip link set eth2 mtu 1500'
