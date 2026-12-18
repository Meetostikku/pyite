sed -i 's/^dhcp-relay=192.168.10.2,192.168.20.50$/dhcp-relay=192.168.10.2,192.168.20.5/' /etc/dnsmasq.conf
pkill dnsmasq; sleep 1; dnsmasq --conf-file=/etc/dnsmasq.conf
