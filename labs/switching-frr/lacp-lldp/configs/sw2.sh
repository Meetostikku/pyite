# sw2: a Linux switch. eth1 and eth2 are both cabled to sw1; eth3 -> pc2
pkill lldpd 2>/dev/null                                # no LLDP yet (switching-lacp-lldp-lldp turns it on)
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 0
ip link set br0 address 02:00:00:00:0b:02
ip link set eth1 address 02:00:00:00:0b:21; ip link set eth2 address 02:00:00:00:0b:22; ip link set eth3 address 02:00:00:00:0b:23
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
