mkdir -p /etc/systemd/system/sysstat-collect.timer.d
printf '[Timer]\nOnCalendar=\nOnCalendar=*:00/2\n' > /etc/systemd/system/sysstat-collect.timer.d/every-2-minutes.conf
systemctl daemon-reload
systemctl restart sysstat-collect.timer
