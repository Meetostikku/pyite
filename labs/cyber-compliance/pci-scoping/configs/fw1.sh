# fw1: the shop's only router and firewall. At the start it routes between all four networks and filters nothing.
for i in 1 2 3 4; do ip link set eth$i mtu 1500; done
ip addr add 203.0.113.1/24 dev eth1
ip addr add 192.168.20.1/24 dev eth2
ip addr add 192.168.21.1/24 dev eth3
ip addr add 192.168.30.1/24 dev eth4
sysctl -qw net.ipv4.ip_forward=1
mkdir -p /root/evidence
true
