# web: the DMZ server. HTTP on 80 (the default page, python http.server), HTTPS on 443 for two names
# (www.example.net and admin.example.net, one self-signed certificate made at boot), and the status-feed
# receiver on TCP 9000.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.20.10/24 dev eth1
ip route add default via 192.168.20.1
mkdir -p /etc/pyite-tls /srv/docs && echo "web docs index" > /srv/docs/index.html
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj /CN=www.example.net \
  -addext "subjectAltName=DNS:www.example.net,DNS:admin.example.net" \
  -keyout /etc/pyite-tls/key.pem -out /etc/pyite-tls/cert.pem >/dev/null 2>&1
cat > /etc/pyite-tls/nginx.conf <<'NG'
worker_processes 1;
pid /run/nginx-tls.pid;
error_log /var/log/nginx-tls.err;
events { worker_connections 128; }
http {
  access_log off;
  server { listen 443 ssl; server_name www.example.net admin.example.net;
           ssl_certificate /etc/pyite-tls/cert.pem; ssl_certificate_key /etc/pyite-tls/key.pem;
           location / { return 200 "hello from $host over TLS\n"; } }
}
NG
mkdir -p /var/lib/nginx/tmp /run/nginx; nginx -c /etc/pyite-tls/nginx.conf
(setsid socat TCP-LISTEN:9000,fork,reuseaddr SYSTEM:'cat >/dev/null' >/dev/null 2>&1 &)
