ip link set eth1 mtu 1500
ip addr add 192.168.20.5/24 dev eth1
ip route replace default via 192.168.20.1
cat > /etc/dnsmasq.conf <<'CONF'
# DHCP only: port=0 turns dnsmasq's DNS server off
port=0
interface=eth1
dhcp-authoritative
log-dhcp
log-facility=/var/log/dnsmasq.log
dhcp-leasefile=/var/lib/misc/dnsmasq.leases
# LAN B: the server's own LAN
dhcp-range=set:lanb,192.168.20.100,192.168.20.150,255.255.255.0,10m
dhcp-option=tag:lanb,option:router,192.168.20.1
# LAN A: reached through a relay on r1
dhcp-range=set:lana,192.168.10.100,192.168.10.150,255.255.255.0,10m
dhcp-option=tag:lana,option:router,192.168.10.1
CONF
mkdir -p /var/lib/misc && dnsmasq --conf-file=/etc/dnsmasq.conf
