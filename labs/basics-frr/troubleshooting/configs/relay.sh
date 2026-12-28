ip link set eth1 mtu 1500
ip route del default dev eth0 2>/dev/null || true
ip addr add 192.168.10.2/24 dev eth1
ip route replace default via 192.168.10.1
cat > /etc/dnsmasq.conf <<'CONF'
# DHCP relay for LAN A: no DNS (port=0), no pools of its own
port=0
dhcp-relay=192.168.10.2,192.168.20.50
log-dhcp
log-facility=/var/log/dnsmasq.log
CONF
dnsmasq --conf-file=/etc/dnsmasq.conf
