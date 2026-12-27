cat > /etc/logrotate.d/orders <<'R'
/var/log/orders/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    postrotate
        systemctl kill -s HUP orders.service
    endscript
}
R
logrotate -f /etc/logrotate.conf
sleep 2
