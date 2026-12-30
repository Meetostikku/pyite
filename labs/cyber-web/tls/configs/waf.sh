# waf: the shop's front door, shop.pyite.lab. nginx here is a reverse proxy: it takes every request on
# 192.168.10.10 and passes it on to the shop. (In the waf series this node also runs ModSecurity; the TLS labs
# leave that out, so what you measure is TLS alone.)
#   eth1 192.168.10.10/24 DMZ, gateway fw1    eth2 192.168.20.1/24 the shop's network
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip addr add 192.168.10.10/24 dev eth1
ip addr add 192.168.20.1/24 dev eth2
ip route add default via 192.168.10.1
sysctl -qw net.ipv4.ip_forward=1
grep -q 'shop.pyite.lab' /etc/hosts || printf '192.168.10.10 shop.pyite.lab\n192.168.3.10 ca.pyite.lab\n' >> /etc/hosts
install -d -m 700 /etc/pyite
printf 'lab-ops-enrol-only\n' > /etc/pyite/ops.pass; chmod 600 /etc/pyite/ops.pass
# lab plumbing, at start-up only: take the lab root CA's certificate into the trust store, as an administrator
# would after checking its fingerprint on ca's console (Task 1 has you check it)
setsid sh -c 'for i in $(seq 120); do
  curl -sfk -m 3 https://ca.pyite.lab/roots.pem -o /etc/pyite/root.crt.new && grep -q BEGIN /etc/pyite/root.crt.new && break; sleep 1
done; mv /etc/pyite/root.crt.new /etc/pyite/root.crt
cp /etc/pyite/root.crt /usr/local/share/ca-certificates/pyite-lab-root.crt; update-ca-certificates >/dev/null 2>&1' </dev/null >/dev/null 2>&1 &

install -d /etc/nginx/tls /run/nginx /var/lib/nginx/tmp
rm -f /etc/nginx/http.d/default.conf
# the TLS settings file every TLS site on waf includes (lab 2 reviews it)
cat > /etc/nginx/tls-policy.conf <<'NG'
# TLS settings for every site on waf. Protocols and cipher order: copied from Alpine's nginx.conf of the time
# (Alpine 3.20), so the shop kept them when Alpine's package stopped setting them.
ssl_protocols TLSv1.1 TLSv1.2 TLSv1.3;
ssl_prefer_server_ciphers on;
# 2025-03 (ticket OPS-112): the warehouse's old handheld scanners could not connect. Lowered OpenSSL's
# security level so they can.
ssl_ciphers HIGH:!aNULL:!MD5:@SECLEVEL=0;
NG
# the site: plain HTTP, passed on to the shop (as hostnet-firewall-reverse-proxy built it)
cat > /etc/nginx/http.d/shop.conf <<'NG'
server {
    listen 80;
    server_name shop.pyite.lab;
    location / {
        proxy_pass http://shop:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
NG
nginx
