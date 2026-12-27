sed -i 's/intranet.pyite.lab,192.168.20.81/intranet.pyite.lab,192.168.20.80/' /etc/dnsmasq.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done; dnsmasq --conf-file=/etc/dnsmasq.conf
