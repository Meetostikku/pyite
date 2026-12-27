cat > /etc/dnsmasq.conf <<'CONF'
# relay only: no DNS (port=0), no pools of its own
port=0
dhcp-relay=192.168.10.2,192.168.20.5
log-dhcp
log-facility=/var/log/dnsmasq.log
CONF
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
