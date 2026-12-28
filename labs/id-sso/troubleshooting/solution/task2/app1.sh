# Apache runs on the machine's own clock again
rm -f /etc/systemd/system/apache2.service.d/environment.conf
systemctl daemon-reload
systemctl restart apache2
