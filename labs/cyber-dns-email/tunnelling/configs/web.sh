# web: a legitimate internet site, so normal lookups and traffic give a baseline. It is authoritative
# for pyite.lab (www) and serves a page. The office resolver has a stub for pyite.lab pointing here.
set -e
ip addr add 198.51.100.10/24 dev eth1
ip route del default 2>/dev/null || true
ip route add default via 198.51.100.1
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 2>/dev/null || true
mkdir -p /etc/nsd /var/log /srv/www

cat > /etc/nsd/pyite.lab.zone <<'ZONE'
$ORIGIN pyite.lab.
$TTL 60
@   IN SOA ns.pyite.lab. root.pyite.lab. (1 60 60 600 60)
@   IN NS  ns.pyite.lab.
ns  IN A   198.51.100.10
@   IN A   198.51.100.10
www IN A   198.51.100.10
ZONE
cat > /etc/nsd/nsd.conf <<'CONF'
server:
  ip-address: 198.51.100.10
  username: ""
  logfile: "/var/log/nsd.log"
  pidfile: "/run/nsd.pid"
  zonesdir: "/etc/nsd"
zone:
  name: "pyite.lab"
  zonefile: "pyite.lab.zone"
CONF
nsd -c /etc/nsd/nsd.conf

printf 'pyite.lab - the real site\n' > /srv/www/index.html
( cd /srv/www && python3 -m http.server 80 >/var/log/web.log 2>&1 ) &
echo web ready
