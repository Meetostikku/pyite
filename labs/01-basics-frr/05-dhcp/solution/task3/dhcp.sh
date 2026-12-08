echo 'dhcp-host=02:00:00:00:10:02,192.168.10.50' >> /etc/dnsmasq.conf
pkill dnsmasq; sleep 1; dnsmasq --conf-file=/etc/dnsmasq.conf
