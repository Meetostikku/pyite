mkdir -p /etc/systemd/system/db-backup.timer.d
printf '[Timer]\nUnit=dbbackup.service\n' > /etc/systemd/system/db-backup.timer.d/unit.conf
systemctl daemon-reload
systemctl restart db-backup.timer
