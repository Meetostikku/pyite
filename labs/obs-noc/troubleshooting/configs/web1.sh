# web1: the service the users and the probe depend on, 203.0.113.10/24 on r4's LAN. nginx answers HTTP on port 80;
# iperf3 servers on 5201 (cli1's steady stream), 5202 (cli2's) and 5203 (free for your own transfers).
ip addr add 203.0.113.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip -6 route del default dev eth0 2>/dev/null || true
ip route replace default via 203.0.113.1
mkdir -p /srv/www /run/nginx /var/log/nginx
echo '<h1>web1</h1>' > /srv/www/index.html
cat > /etc/nginx/nginx.conf <<'CONF'
# web1's web server: one static page
worker_processes 1;
pid /run/nginx/nginx.pid;
error_log /var/log/nginx/error.log warn;
events { worker_connections 256; }
http {
  access_log /var/log/nginx/access.log;
  server { listen 80; root /srv/www; }
}
CONF
pgrep -x nginx >/dev/null || nginx
for p in 5201 5202 5203; do iperf3 -s -p $p -D; done
true
