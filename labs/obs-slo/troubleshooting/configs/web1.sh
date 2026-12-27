# web1: the service (Debian, nginx). Its page is all the "users" at the two sites ask for.
ip addr add 192.168.3.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.3.1
mkdir -p /var/www/html
printf '<!doctype html><title>web1</title><p>web1 is up.</p>\n' > /var/www/html/index.html
cat > /etc/nginx/sites-enabled/default <<'CONF'
# web1's one site: a small static page on port 80
server {
  listen 80 default_server;
  root /var/www/html;
  index index.html;
  access_log /var/log/nginx/access.log;
}
CONF
systemctl restart nginx
true
