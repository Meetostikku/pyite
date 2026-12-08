# pc2: Engineering's lab switch on sw2. It runs spanning tree too (a bridge with its own address).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge stp_state 1
ip link set br0 address 02:00:00:00:0b:22
ip link set eth1 mtu 1500; ip link set eth1 master br0; ip link set eth1 up
ip link set br0 up
ip addr add 192.168.1.12/24 dev br0
ip route del default dev eth0 2>/dev/null || true
