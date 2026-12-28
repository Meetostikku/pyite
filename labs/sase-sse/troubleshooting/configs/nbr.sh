# nbr: the payroll database's web console, the server next to the HR app at head office (10.0.2.10/24, its router is hq), on port 80. Private address only: nothing on the
# Internet has a route to it.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 10.0.2.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.2.1
mkdir -p /srv/www && echo "Payroll console: administrators only" > /srv/www/index.html
pkill -f 'http.server 80' 2>/dev/null
setsid python3 -m http.server 80 --directory /srv/www </dev/null >/var/log/web.log 2>&1 &
