cat > /etc/systemd/system/srvcheck.service <<'UNIT'
[Unit]
Description=Office server check: newest backup and disk space

[Service]
Type=oneshot
ExecStart=/usr/local/bin/srvcheck -q
UNIT
cat > /etc/systemd/system/srvcheck.timer <<'UNIT'
[Unit]
Description=Run srvcheck every hour

[Timer]
OnCalendar=hourly
Persistent=true

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now srvcheck.timer
systemctl start srvcheck.service
