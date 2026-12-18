cat > /etc/logrotate.d/orders <<'R'
/var/log/orders/*.log {
    daily
    maxsize 1M
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    postrotate
        systemctl kill -s HUP orders.service
    endscript
}
R
mkdir -p /etc/systemd/system/logrotate.timer.d
printf '[Timer]\nOnCalendar=\nOnCalendar=hourly\n' > /etc/systemd/system/logrotate.timer.d/hourly.conf
systemctl daemon-reload
systemctl restart logrotate.timer
