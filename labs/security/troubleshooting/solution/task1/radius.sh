sed -i 's/^  ipaddr = .*/  ipaddr = 192.168.10.2/' /etc/raddb/clients.conf
pkill -x radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
