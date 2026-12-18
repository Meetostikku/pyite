cat > /etc/systemd/system/statuspage.service <<'UNIT'
[Unit]
Description=srv1 status page writer
Wants=nginx.service
After=nginx.service

[Service]
Type=exec
User=statuspage
ExecStart=/usr/local/bin/statuspage
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now statuspage.service
