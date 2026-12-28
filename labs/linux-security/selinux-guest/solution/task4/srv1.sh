# put the folder's label back to what the policy says for /var/log/app, then let rsyslog open the file again
restorecon -Rv /var/log/app
systemctl restart rsyslog
/usr/local/bin/orders-app 1002
