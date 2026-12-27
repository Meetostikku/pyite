sed -i 's/@@192.168.1.20:514/@192.168.1.20:514/' /etc/rsyslog.d/90-forward.conf
systemctl restart rsyslog.service
sleep 12
