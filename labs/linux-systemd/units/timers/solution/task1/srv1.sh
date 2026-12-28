cat > /etc/cron.d/status-snapshot <<'CRON'
# copy the status page every minute (a real snapshot would run less often)
* * * * * root cp /var/www/html/status.txt /var/backups/status-cron.txt
CRON
