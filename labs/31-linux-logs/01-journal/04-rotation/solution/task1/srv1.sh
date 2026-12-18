cat > /etc/logrotate.d/orders <<'R'
/var/log/orders/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
}
R
