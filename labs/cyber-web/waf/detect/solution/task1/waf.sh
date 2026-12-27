# Task 1: nginx on waf as the shop's reverse proxy (as in hostnet-firewall-reverse-proxy)
cat > /etc/nginx/sites-available/shop <<'CONF'
# waf: the shop's reverse proxy. Customers connect here; nginx opens its own connection to shop.
upstream shop_app {
    server 192.168.30.10:80;
}
server {
    listen 192.168.20.10:80;
    server_name waf;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
CONF
ln -sf ../sites-available/shop /etc/nginx/sites-enabled/shop
nginx -t && systemctl enable nginx.service && systemctl restart nginx.service && sleep 1
