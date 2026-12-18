systemctl enable --now rsyslog.service
sleep 2
logger -t probe "rsyslog is on"
sleep 1
