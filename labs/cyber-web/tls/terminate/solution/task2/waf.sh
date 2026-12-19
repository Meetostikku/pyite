# Task 2: HTTPS on 443 with the new certificate, a permanent redirect from HTTP, and HSTS for two years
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
    location / {
        proxy_pass http://shop:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
NG
nginx -t && nginx -s reload && sleep 1
