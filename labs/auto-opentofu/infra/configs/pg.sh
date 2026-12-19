# pg: PostgreSQL 16, where OpenTofu keeps its state (the pg backend). Two databases, one per environment, each with
# its own login role that may use only its own database. Test passwords for this lab series only; ctl and ctl2 keep
# them in /root/.pgpass, never in the OpenTofu code.
ip addr add 192.168.0.30/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null
D=/var/lib/postgresql/data
mkdir -p /run/postgresql && chown postgres:postgres /run/postgresql
rm -rf "$D"
# local connections (psql inside this node, as the postgres superuser) need no password; network ones do
su postgres -s /bin/sh -c "initdb -D $D -U postgres --auth-local=trust --auth-host=scram-sha-256" >/var/log/initdb.log 2>&1
cat >> "$D/postgresql.conf" <<'CONF'
listen_addresses = '192.168.0.30'
log_connections = on
log_disconnections = on
CONF
# who may connect from the lab LAN, to which database: each role to its own database, nothing else
cat > "$D/pg_hba.conf" <<'HBA'
# TYPE  DATABASE      USER          ADDRESS          METHOD
local   all           all                            trust
host    tofu_prod     tofu_prod     192.168.0.0/24   scram-sha-256
host    tofu_staging  tofu_staging  192.168.0.0/24   scram-sha-256
host    all           all           0.0.0.0/0        reject
HBA
su postgres -s /bin/sh -c "pg_ctl -D $D -l /var/lib/postgresql/server.log start" >/dev/null
for i in $(seq 1 30); do pg_isready -q -h /run/postgresql && break; sleep 1; done
psql -U postgres -q <<'SQL'
create role tofu_prod login password 'prod-state-lab-pw';
create role tofu_staging login password 'staging-state-lab-pw';
create database tofu_prod owner tofu_prod;
create database tofu_staging owner tofu_staging;
revoke connect on database tofu_prod from public;
revoke connect on database tofu_staging from public;
SQL

# pg-locks: who holds an OpenTofu state lock right now (Tests panel, and the workbooks)
cat > /usr/local/bin/pg-locks <<'SH'
#!/bin/sh
# OpenTofu's pg backend locks with PostgreSQL advisory locks: one row in pg_locks per lock held, joined here with
# pg_stat_activity to show which connection (client address, user, since when) holds it.
for db in tofu_prod tofu_staging; do
  echo "== $db"
  psql -U postgres -d "$db" -X -P footer=off -c "select l.pid, a.usename as user, a.client_addr as client, l.objid as key,
    l.granted, a.state, to_char(a.backend_start, 'HH24:MI:SS') as connected
    from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'advisory' and l.database = (select oid from pg_database where datname = current_database())"
done
SH
# pg-states: the state rows OpenTofu keeps, one per workspace
cat > /usr/local/bin/pg-states <<'SH'
#!/bin/sh
# One row per workspace in terraform_remote_state.states (the pg backend's table): its id (the lock key), its name,
# and the state's serial and resource count read from the JSON in the data column.
for db in tofu_prod tofu_staging; do
  echo "== $db"
  psql -U postgres -d "$db" -X -P footer=off -c "select id, name, (data::json->>'serial')::int as serial,
    json_array_length(data::json->'resources') as resources, length(data) as bytes from terraform_remote_state.states order by id" 2>/dev/null \
    || echo "(no state table yet)"
done
SH
chmod +x /usr/local/bin/pg-locks /usr/local/bin/pg-states
