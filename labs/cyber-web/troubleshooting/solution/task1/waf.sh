# Ticket 1: the checkout's address exclusion follows the form to the page it posts to now, /checkout/delivery.
# It stays as narrow as before: two rules, one argument, one page.
f=/etc/nginx/waf/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf
sed -i 's|^SecRule REQUEST_FILENAME "@streq /checkout" \\$|SecRule REQUEST_FILENAME "@streq /checkout/delivery" \\|' $f
nginx -t && systemctl reload nginx.service && sleep 1
