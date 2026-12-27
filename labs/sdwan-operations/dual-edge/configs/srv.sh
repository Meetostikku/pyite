# srv: head office's server on 10.0.0.0/24, its gateway hq 10.0.0.1. A web page on TCP 80 for pc to open.
ip addr add 10.0.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.0.1
sysctl -qw net.ipv4.icmp_ratelimit=0
mkdir -p /srv/www && echo "hello from srv at head office" > /srv/www/index.html
(cd /srv/www && setsid python3 -m http.server 80 </dev/null >/dev/null 2>&1 &)
true
