rm -f /etc/cron.d/report-cache
systemctl restart cron.service
sleep 2
pkill -f '/usr/local/sbin/report-cach[e]'
sleep 1
true
