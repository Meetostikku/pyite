systemctl edit --stdin --drop-in=restart nginx.service <<'DROPIN'
[Service]
Restart=on-failure
RestartSec=2
DROPIN
