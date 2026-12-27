# sw1: the server LAN's switch, a Linux bridge joining every port. It has no address of its own.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link show br0 >/dev/null 2>&1 || ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
true
