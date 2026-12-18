sed -i '/^Conflicts=queue-worker.service$/d' /etc/systemd/system/queue-snapshot.service
systemctl daemon-reload
systemctl start queue-worker.service
