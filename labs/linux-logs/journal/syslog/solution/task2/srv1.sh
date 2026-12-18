echo 'local3.*    /var/log/billing.log' > /etc/rsyslog.d/50-billing.conf
systemctl restart rsyslog.service
sleep 12
