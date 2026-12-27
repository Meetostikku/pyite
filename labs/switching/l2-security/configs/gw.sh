# gw: the office router and its DHCP server. It answers DHCP after 2 s, like a busy server.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 down; ip link set eth1 address 02:00:00:00:00:01 mtu 1500; ip link set eth1 up
ip addr add 192.168.1.1/24 dev eth1
ip route del default dev eth0 2>/dev/null || true
cat > /etc/dnsmasq.conf <<'CONF'
port=0
interface=eth1
dhcp-authoritative
dhcp-reply-delay=2
log-dhcp
log-facility=/var/log/dnsmasq.log
dhcp-leasefile=/var/lib/misc/dnsmasq.leases
dhcp-range=192.168.1.100,192.168.1.150,255.255.255.0,10m
dhcp-option=option:router,192.168.1.1
CONF
mkdir -p /var/lib/misc && dnsmasq --conf-file=/etc/dnsmasq.conf
