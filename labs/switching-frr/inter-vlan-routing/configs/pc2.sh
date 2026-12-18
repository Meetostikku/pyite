# pc2: Engineering (VLAN 20). No default gateway yet.
pkill lldpd 2>/dev/null                                # keep the LAN quiet: only traffic you send
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down
ip link set eth1 address 02:00:00:00:00:12 mtu 1500
ip link set eth1 up
ip addr add 192.168.20.12/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
