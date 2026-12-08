# pc3: one host on the office LAN, with an easy-to-read MAC address
pkill lldpd 2>/dev/null                                # keep the LAN quiet: only traffic you send
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1          # (no IPv6 chatter either)
ip link set eth1 down
ip link set eth1 address 02:00:00:00:00:13 mtu 1500
ip link set eth1 up
ip addr add 192.168.1.13/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
# pc3 sends its logs to the recorder (pc4); the recorder's address is set by hand, so pc3 never asks for it
ip neigh replace 192.168.1.14 lladdr 02:00:00:00:00:14 dev eth1 nud permanent
