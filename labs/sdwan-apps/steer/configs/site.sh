# The in-lab "Internet" sites: three SaaS apps (video, payroll, docs), a news site and the DNS that names
# them. Each site answers HTTPS with a page that says which address it saw the request come from. The
# certificates are made here at start, self-signed, for this lab only.
case "$(hostname)" in
  video)   name=video.example;   me=192.0.2.10; gw=192.0.2.9 ;;
  payroll) name=payroll.example; me=192.0.2.18; gw=192.0.2.17 ;;
  docs)    name=docs.example;    me=192.0.2.26; gw=192.0.2.25 ;;
  web)     name=news.example;    me=192.0.2.53; gw=192.0.2.54 ;;
esac
ip addr add "$me/30" dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via "$gw"
# the image's stand-in listeners on 443 (and 53 on web) give way to the real ones; nf-services starts them
# dual-stack (TCP6-LISTEN, UDP6-RECVFROM) since #2800, so match both forms (#2839)
pkill -f "TCP6?-LISTEN:443" 2>/dev/null
[ "$(hostname)" = web ] && pkill -f "UDP6?-RECVFROM:53" 2>/dev/null
mkdir -p /etc/site
[ -f /etc/site/key.pem ] || openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=$name" \
  -addext "subjectAltName=DNS:$name" -keyout /etc/site/key.pem -out /etc/site/cert.pem >/dev/null 2>&1
cat > /etc/site/nginx.conf <<NGINX
pid /run/site-nginx.pid;
error_log /var/log/site-error.log;
events {}
http {
  access_log /var/log/site-access.log;
  server {
    listen $me:443 ssl;
    server_name $name;
    ssl_certificate /etc/site/cert.pem;
    ssl_certificate_key /etc/site/key.pem;
    default_type text/plain;
    location / { return 200 "$name: hello, seen from \$remote_addr\n"; }
  }
}
NGINX
pgrep -f "nginx -c /etc/site/nginx.conf" >/dev/null || nginx -c /etc/site/nginx.conf
# the DNS for the lab's names: answers with a time to live (TTL) of 300 seconds, as many SaaS names do
if [ "$(hostname)" = web ]; then
  pgrep -f "dnsmasq --conf-file=/etc/site/dns.conf" >/dev/null || {
    cat > /etc/site/dns.conf <<'DNS'
no-resolv
no-hosts
listen-address=192.0.2.53
bind-interfaces
local-ttl=300
local=/example/
host-record=video.example,192.0.2.10
host-record=payroll.example,192.0.2.18
host-record=docs.example,192.0.2.26
host-record=news.example,192.0.2.53
DNS
    dnsmasq --conf-file=/etc/site/dns.conf
  }
fi
true
