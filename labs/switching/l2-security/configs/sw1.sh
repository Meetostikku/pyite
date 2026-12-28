# sw1: a small access switch. eth1 -> gw (router and DHCP server), eth2 -> pc1, eth3 -> rogue (a visitor's desk)
# Its MAC table holds only 64 addresses (fdb_max_learned), like a cheap switch's.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 fdb_max_learned 64
ip link set br0 address 02:00:00:00:0b:01
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
