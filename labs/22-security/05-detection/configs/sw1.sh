# sw1: the access switch. eth1 uplink to r1, eth2 pc1, eth4 pc2; eth3 goes to the IDS and isn't in the bridge.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth4; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip link set eth3 up
