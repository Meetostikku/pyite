sed -i '/^Environment=SYNC_INTERVAL=10$/a EnvironmentFile=/etc/orders-sync/orders-sync.env' /etc/containers/systemd/orders-sync.container
systemctl daemon-reload
systemctl reset-failed orders-sync.service
systemctl restart orders-sync.service
sleep 2
