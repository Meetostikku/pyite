# br1: a plain Linux bridge between rb and srv1, a switch with no addresses. Lab 5 turns it into a
# transparent firewall.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link add br0 type bridge
for i in eth1 eth2; do ip link set $i master br0; ip link set $i up; done
ip link set br0 up
