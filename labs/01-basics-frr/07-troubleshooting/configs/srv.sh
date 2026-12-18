ip link set eth1 mtu 1500
ip addr add 192.168.20.5/24 dev eth1
ip route replace default via 192.168.20.1
cat > /etc/dnsmasq.conf <<'CONF'
# DHCP for LAN A (through r1's relay) and DNS for pyite.lab
interface=eth1
no-resolv
dhcp-authoritative
log-dhcp
log-queries
log-facility=/var/log/dnsmasq.log
dhcp-leasefile=/var/lib/misc/dnsmasq.leases
dhcp-range=set:lana,192.168.10.100,192.168.10.150,255.255.255.0,10m
dhcp-option=tag:lana,option:router,192.168.10.1
dhcp-option=option:dns-server,192.168.20.5
# names
host-record=srv.pyite.lab,192.168.20.5
host-record=intranet.pyite.lab,192.168.20.81
CONF
mkdir -p /var/lib/misc && dnsmasq --conf-file=/etc/dnsmasq.conf
