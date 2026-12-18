sed -i 's/^cache_mb=.*/cache_mb=16/' /etc/cachesvc.conf
systemctl reset-failed cachesvc 2>/dev/null
systemctl restart cachesvc
sleep 1
