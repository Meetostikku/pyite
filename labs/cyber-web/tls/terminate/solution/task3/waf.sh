# Task 3: tell the shop the customer used HTTPS, and mark the shop's token cookie Secure on its way out
cat > /etc/nginx/http.d/shop.conf <<'NG'
server {
    listen 80;
    server_name shop.pyite.lab;
    return 301 https://shop.pyite.lab$request_uri;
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
