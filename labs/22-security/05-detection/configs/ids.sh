# ids: the intrusion detection system. eth1 receives the mirror (no address: it only listens);
# eth2 is its management address. Suricata is installed but not started.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 up promisc on
ip addr add 192.168.30.20/24 dev eth2
ip route del default dev eth0 2>/dev/null || true
ip route add default via 192.168.30.1
mkdir -p /etc/suricata/rules /var/log/suricata
: > /etc/suricata/rules/local.rules
