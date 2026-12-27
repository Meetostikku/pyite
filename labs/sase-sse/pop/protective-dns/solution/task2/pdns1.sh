# Task 2: the company's DNS policy as a Response Policy Zone (RPZ), read from a local file. Each owner name is a query name
# trigger; its record is the action: an address (Local Data, the PoP's block page) or CNAME . (NXDOMAIN).
cat > /etc/unbound/rpz/harbor.rpz <<'ZONE'
$ORIGIN rpz.harbor.
$TTL 60
@                     IN SOA localhost. hostmaster.harbor.example. (1 3600 600 86400 60)
@                     IN NS  localhost.
harbor-login.example  IN A     198.51.100.2
badware.example       IN CNAME .
*.badware.example     IN CNAME .
ZONE
cat > /etc/unbound/unbound.conf.d/rpz.conf <<'CONF'
server:
  module-config: "respip iterator"
rpz:
  name: "rpz.harbor"
  zonefile: "/etc/unbound/rpz/harbor.rpz"
  rpz-log: yes
  rpz-log-name: "harbor-dns-policy"
CONF
unbound-checkconf /etc/unbound/unbound.conf
pkill -x unbound 2>/dev/null; for _ in $(seq 20); do pgrep -x unbound >/dev/null || break; sleep 0.3; done
unbound -c /etc/unbound/unbound.conf
