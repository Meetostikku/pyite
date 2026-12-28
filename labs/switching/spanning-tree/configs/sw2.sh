# sw2: floor switch. eth1 -> sw1, eth2 -> sw3, eth3 -> pc2 (Engineering's lab switch)
pkill lldpd 2>/dev/null                                # keep the LAN quiet: only traffic you send
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 1                # classic spanning tree (802.1D), default priority 32768
ip link set br0 address 02:00:00:00:0b:02
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
