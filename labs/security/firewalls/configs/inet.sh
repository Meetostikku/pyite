# inet: a host on the Internet. It has no route to private addresses, like any Internet host.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 203.0.113.10/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
