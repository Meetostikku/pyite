# a switch: a Linux bridge with three ports; MAC learning is on, STP is off (no loops here)
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1   # the switch itself stays silent
ip link add br0 type bridge stp_state 0
for i in eth1 eth2 eth3; do ip link set $i mtu 1500; ip link set $i master br0; ip link set $i up; done
ip link set br0 up
ip route del default dev eth0 2>/dev/null || true
# start with an empty MAC table: forget anything heard while the lab was booting
setsid nohup sh -c 'sleep 15; bridge fdb flush dev br0 dynamic' >/dev/null 2>&1 < /dev/null &
