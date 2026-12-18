cat > /etc/nginx/sites-available/office <<'CONF'
# gw1: the office web site, published on the public address and served by the LAN's web servers
upstream office_web {
    server 192.168.10.10:80;
}
server {
    listen 203.0.113.1:80;
    location / {
        proxy_pass http://office_web;
    }
}
CONF
ln -sf ../sites-available/office /etc/nginx/sites-enabled/office
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl enable nginx.service && systemctl restart nginx.service
