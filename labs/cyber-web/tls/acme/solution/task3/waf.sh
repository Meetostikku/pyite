# Task 3: renew now (a 24-hour certificate always has under 30 days left), reload nginx only when it changed,
# and let crond run the same command every day
LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego run --server https://ca.pyite.lab/acme/acme/directory \
  --email ops@pyite.lab --accept-tos --domains shop.pyite.lab \
  --http --http.webroot /var/www/acme --path /etc/lego \
  --renew-days 30 --no-random-sleep --deploy-hook "nginx -s reload"
sleep 1
cat > /etc/crontabs/root <<'CRON'
# renew shop.pyite.lab's certificate every day at 03:17 (--renew-days 30: lego renews when under 30 days are left)
17 3 * * * LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego run --server https://ca.pyite.lab/acme/acme/directory --email ops@pyite.lab --accept-tos --domains shop.pyite.lab --http --http.webroot /var/www/acme --path /etc/lego --renew-days 30 --deploy-hook "nginx -s reload"
CRON
pidof crond >/dev/null || crond
