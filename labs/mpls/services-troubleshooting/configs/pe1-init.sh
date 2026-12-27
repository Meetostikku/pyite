# pe1: interface and kernel settings, run once at deploy; labctl takes this script off the node afterwards (#1854)
ip link add cust-a type vrf table 100
ip link set cust-a up
ip link set eth2 master cust-a
ip route add table 100 unreachable default metric 4278198272
sysctl -qw net.mpls.conf.cust-a.input=1
ip link add cust-b type vrf table 200
ip link set cust-b up
ip link set eth3 master cust-b
ip route add table 200 unreachable default metric 4278198272
sysctl -qw net.mpls.conf.cust-b.input=1
ip link add shared type vrf table 300
ip link set shared up
ip link set eth4 master shared
ip route add table 300 unreachable default metric 4278198272
sysctl -qw net.mpls.conf.shared.input=1
