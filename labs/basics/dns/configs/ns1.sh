ip link set eth1 mtu 1500
ip addr add 10.0.0.4/24 dev eth1
mkdir -p /etc/nsd
cat > /etc/nsd/nsd.conf <<'CONF'
server:
  ip-address: 0.0.0.0
  zonesdir: /etc/nsd
  pidfile: /run/nsd.pid
  username: ""
  database: ""
  verbosity: 1
CONF
cat >> /etc/nsd/nsd.conf <<'CONF'
zone:
  name: "pyite.lab."
  zonefile: pyite.lab.zone
zone:
  name: "0.0.10.in-addr.arpa."
  zonefile: 0.0.10.zone
CONF
cat > /etc/nsd/pyite.lab.zone <<'ZONE'
$TTL 300
@      SOA  ns1.pyite.lab. admin.pyite.lab. 1 3600 600 86400 300
@      NS   ns1
ns1    A    10.0.0.4
www    A    10.0.0.80
ZONE
cat > /etc/nsd/0.0.10.zone <<'ZONE'
$TTL 300
@      SOA  ns1.pyite.lab. admin.pyite.lab. 1 3600 600 86400 300
@      NS   ns1.pyite.lab.
ZONE
nsd -c /etc/nsd/nsd.conf
# wait until nsd answers for its zones: a resolver that asks earlier hears nothing and stops asking this server
# for a while, so the lab's lookups fail although every server is up (#2904)
for z in pyite.lab. 0.0.10.in-addr.arpa.; do
  for i in $(seq 50); do dig +short +time=1 +tries=1 SOA "$z" @10.0.0.4 | grep -q . && break; sleep 0.2; done
done
