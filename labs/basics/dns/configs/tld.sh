ip link set eth1 mtu 1500
ip addr add 10.0.0.3/24 dev eth1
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
  name: "lab."
  zonefile: lab.zone
CONF
cat > /etc/nsd/lab.zone <<'ZONE'
$TTL 3600
@               SOA  ns.tld.lab. admin.tld.lab. 1 3600 600 86400 300
@               NS   ns.tld.lab.
ns.tld          A    10.0.0.3
a.root          A    10.0.0.2
; delegation: pyite.lab. is answered by ns1.pyite.lab.
pyite           NS   ns1.pyite.lab.
ns1.pyite       A    10.0.0.4
ZONE
nsd -c /etc/nsd/nsd.conf
# wait until nsd answers for its zones: a resolver that asks earlier hears nothing and stops asking this server
# for a while, so the lab's lookups fail although every server is up (#2904)
for z in lab.; do
  for i in $(seq 50); do dig +short +time=1 +tries=1 SOA "$z" @10.0.0.3 | grep -q . && break; sleep 0.2; done
done
