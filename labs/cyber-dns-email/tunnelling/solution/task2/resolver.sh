# A Response Policy Zone (RPZ) that answers NXDOMAIN for the attacker's tunnel domain and anything
# under it. The resolver will no longer carry queries for t.attacker.example, so a recursive tunnel or
# exfiltration through it stops, while the rest of DNS keeps working.
mkdir -p /etc/unbound/unbound.conf.d
cat > /etc/unbound/rpz.zone <<'ZONE'
$ORIGIN rpz.office.
$TTL 60
@                       IN SOA localhost. root.localhost. (1 60 60 600 60)
@                       IN NS  localhost.
attacker.example        IN CNAME .
*.attacker.example      IN CNAME .
ZONE
cat > /etc/unbound/unbound.conf.d/rpz.conf <<'CONF'
server:
  module-config: "respip validator iterator"
rpz:
  name: "rpz.office"
  zonefile: "/etc/unbound/rpz.zone"
  rpz-log: yes
  rpz-log-name: "office-rpz"
CONF
# restart Unbound so the RPZ takes effect (the query log continues in the same file)
pkill -x unbound 2>/dev/null || true
for i in $(seq 1 20); do pgrep -x unbound >/dev/null || break; sleep 0.3; done
unbound -c /etc/unbound/unbound.conf
