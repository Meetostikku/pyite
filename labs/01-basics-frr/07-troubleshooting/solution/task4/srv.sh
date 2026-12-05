sed -i 's/intranet.pyite.lab,192.168.20.81/intranet.pyite.lab,192.168.20.80/' /etc/dnsmasq.conf
pkill dnsmasq; sleep 1; dnsmasq --conf-file=/etc/dnsmasq.conf
