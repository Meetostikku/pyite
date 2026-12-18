cat >> /etc/containers/systemd/clock.container <<'EOF2'

[Service]
Restart=always

[Install]
WantedBy=multi-user.target
EOF2
systemctl daemon-reload
systemctl restart clock.service
sleep 2
