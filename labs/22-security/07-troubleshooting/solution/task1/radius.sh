sed -i 's/^  ipaddr = .*/  ipaddr = 192.168.10.2/' /etc/raddb/clients.conf
pkill -x radiusd; sleep 1
radiusd -l /var/log/radius/radius.log
