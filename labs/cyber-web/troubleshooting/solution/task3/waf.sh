# Ticket 3: send the intermediate CA's certificate with the shop's own, leaf first, as RFC 8446 §4.4.2 asks.
cd /etc/nginx/tls || exit 1
cat shop.crt intermediate.crt > shop-chain.crt
sed -i 's|ssl_certificate     /etc/nginx/tls/shop.crt;|ssl_certificate     /etc/nginx/tls/shop-chain.crt;|' /etc/nginx/sites-available/shop
nginx -t && systemctl reload nginx.service && sleep 1
