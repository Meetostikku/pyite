cat > /etc/systemd/system/status-snapshot.service <<'UNIT'
[Unit]
Description=Copy the status page to /var/backups

[Service]
Type=oneshot
ExecStart=/bin/cp /var/www/html/status.txt /var/backups/status-timer.txt
UNIT
cat > /etc/systemd/system/status-snapshot.timer <<'UNIT'
[Unit]
Description=Copy the status page every five minutes

[Timer]
OnCalendar=*:0/5
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now status-snapshot.timer
systemctl start status-snapshot.service
