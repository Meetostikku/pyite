ip link set eth1 mtu 1500
ip addr add 10.0.0.2/24 dev eth1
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
  name: "."
  zonefile: root.zone
CONF
cat > /etc/nsd/root.zone <<'ZONE'
$TTL 3600
.                     SOA  a.root.lab. admin.root.lab. 1 3600 600 86400 300
.                     NS   a.root.lab.
a.root.lab.           A    10.0.0.2
; delegations: who to ask about lab. and about 10.0.0.x reverse names
lab.                  NS   ns.tld.lab.
ns.tld.lab.           A    10.0.0.3
0.0.10.in-addr.arpa.  NS   ns1.pyite.lab.
ns1.pyite.lab.        A    10.0.0.4
ZONE
nsd -c /etc/nsd/nsd.conf
# wait until nsd answers for its zones: a resolver that asks earlier hears nothing and stops asking this server
# for a while, so the lab's lookups fail although every server is up (#2904)
for z in .; do
  for i in $(seq 50); do dig +short +time=1 +tries=1 SOA "$z" @10.0.0.2 | grep -q . && break; sleep 0.2; done
done
