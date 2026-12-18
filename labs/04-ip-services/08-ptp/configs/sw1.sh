# the site switch: a plain Linux bridge. It forwards PTP like any other frame and knows nothing
# about time. No IGMP snooping: multicast is flooded to every port.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0 mcast_snooping 0
for i in eth1 eth2 eth3 eth4; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
