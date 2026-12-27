sed -i 's/^dhcp-relay=192.168.10.2,192.168.20.50$/dhcp-relay=192.168.10.2,192.168.20.5/' /etc/dnsmasq.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
