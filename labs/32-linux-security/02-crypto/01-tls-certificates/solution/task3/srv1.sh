# Task 3: install the certificate and chain, and serve them from a systemd unit running openssl s_server
cd /etc/ssl/office || exit 1
install -m 644 /srv/drop/srv1.crt srv1.crt
install -m 644 /srv/drop/inter.crt inter.crt
cat > /etc/systemd/system/office-tls.service <<'UNIT'
[Unit]
Description=Office intranet over TLS (openssl s_server, lab only)
After=network.target

[Service]
WorkingDirectory=/srv/www
ExecStart=/usr/bin/openssl s_server -accept 8443 -cert /etc/ssl/office/srv1.crt -key /etc/ssl/office/srv1.key -cert_chain /etc/ssl/office/inter.crt -WWW -quiet
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable office-tls.service >/dev/null 2>&1
systemctl restart office-tls.service
sleep 1
