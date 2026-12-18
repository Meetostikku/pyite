# IPv6 only. The global address comes from the router's Router Advertisements (SLAAC).
# The token fixes the last 64 bits at ::10, so the lab's addresses are predictable.
sysctl -qw net.ipv6.conf.eth1.accept_ra=1 net.ipv6.conf.eth1.autoconf=1
ip token set ::10 dev eth1
# the management network's IPv6 default route would compete with the one the router advertises
ip -6 route del default dev eth0 2>/dev/null
ip link set eth1 up
