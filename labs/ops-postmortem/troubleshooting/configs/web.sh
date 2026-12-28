#!/bin/bash
# web1 and web2: the Copperleaf shop, nginx serving the shop's page on / and a health answer on /healthz. web1 sits
# on core1's shop LAN, web2 on core2's; customers reach either one (the shop is up when one answers).
n=$(hostname | tr -dc 0-9)                       # web1 -> 1
ip addr add 192.168.0.3$n/24 dev eth1 2>/dev/null   # ops LAN: management only, no route through it
ip link set eth1 mtu 1500 up
if [ "$n" = 1 ]; then a=198.51.100.10; gw=198.51.100.1; else a=198.51.100.74; gw=198.51.100.65; fi
ip addr add $a/26 dev eth2 2>/dev/null
ip link set eth2 up
ip route replace default via $gw dev eth2
ip -6 route del default dev eth0 2>/dev/null
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
mkdir -p /var/www/shop
printf '<!doctype html>\n<title>Copperleaf Outfitters</title>\n<h1>Copperleaf Outfitters</h1>\n<p>Served by %s</p>\n' "$(hostname)" > /var/www/shop/index.html
cat > /etc/nginx/sites-enabled/default <<NGX
server {
    listen 80 default_server;
    root /var/www/shop;
    index index.html;
    location = /healthz { default_type text/plain; return 200 "ok $(hostname)\n"; }
}
NGX
systemctl enable --now nginx.service 2>/dev/null; systemctl reload nginx.service 2>/dev/null
true
