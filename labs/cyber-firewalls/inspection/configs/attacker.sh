# attacker: a machine on the guest LAN that someone has taken over. It can reach the firewall's inside
# interface through ra, like any guest.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.11.10/24 dev eth1
ip route add default via 192.168.11.1
