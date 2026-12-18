sed -i 's/^PublishPort=[0-9.]*:8080:8080$/PublishPort=8080:8080/' /etc/containers/systemd/status-page.container
systemctl daemon-reload
systemctl restart status-page.service
sleep 2
