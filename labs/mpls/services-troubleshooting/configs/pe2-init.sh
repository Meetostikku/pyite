# pe2: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link add cust-a type vrf table 100
ip link set cust-a up
ip link set eth2 master cust-a
ip route add table 100 unreachable default metric 4278198272
sysctl -qw net.mpls.conf.cust-a.input=1
