# Ticket 4: tell the shop how the customer connected. Behind the proxy the shop sees only waf's plain HTTP, so
# without this header every request for /login or /account looks like plain HTTP and is redirected again.
grep -q 'X-Forwarded-Proto' /etc/nginx/sites-available/shop || \
  sed -i 's|^        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;$|&\n        proxy_set_header X-Forwarded-Proto $scheme;|' /etc/nginx/sites-available/shop
nginx -t && systemctl reload nginx.service && sleep 1
