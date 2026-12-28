echo 'dhcp-host=02:00:00:00:10:02,192.168.10.50' >> /etc/dnsmasq.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
