# Task 2: answer HTTP-01 challenges on port 80, get the first certificate with lego, then serve it
install -d /var/www/acme
cat > /etc/nginx/http.d/shop.conf <<'NG'
server {
    listen 80;
    server_name shop.pyite.lab;
    location /.well-known/acme-challenge/ {
        root /var/www/acme;
    }
    location / {
        return 301 https://shop.pyite.lab$request_uri;
    }
}
server {
    listen 443 ssl;
    server_name shop.pyite.lab;
    ssl_certificate     /etc/nginx/tls/shop.crt;
    ssl_certificate_key /etc/nginx/tls/shop.key;
    include /etc/nginx/tls-policy.conf;
    add_header Strict-Transport-Security "max-age=63072000" always;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_cookie_flags token secure;
    location / {
        proxy_pass http://shop:3000;
    }
}
NG
nginx -t && nginx -s reload && sleep 1
[ -f /etc/lego/certificates/shop.pyite.lab.crt ] || \
  LEGO_CA_CERTIFICATES=/etc/pyite/root.crt lego --server https://ca.pyite.lab/acme/acme/directory \
    --email ops@pyite.lab --accept-tos --domains shop.pyite.lab \
    --http --http.webroot /var/www/acme --path /etc/lego run
sed -i 's#/etc/nginx/tls/shop.crt#/etc/lego/certificates/shop.pyite.lab.crt#; s#/etc/nginx/tls/shop.key#/etc/lego/certificates/shop.pyite.lab.key#' /etc/nginx/http.d/shop.conf
nginx -t && nginx -s reload && sleep 1
