ip link set eth1 mtu 1500
ip addr add 10.0.0.53/24 dev eth1
cat > /etc/unbound/root.hints <<'HINTS'
.            3600000  NS  a.root.lab.
a.root.lab.  3600000  A   10.0.0.2
HINTS
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 0.0.0.0
  access-control: 10.0.0.0/24 allow
  root-hints: /etc/unbound/root.hints
  module-config: "iterator"
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  verbosity: 1
  qname-minimisation: no
  # remember "no such name" for at most 10 s, so a record you have just added shows up quickly
  cache-max-negative-ttl: 10
  # our "Internet" uses private 10.x addresses: let reverse lookups for them through
  local-zone: "10.in-addr.arpa." nodefault
CONF
unbound -c /etc/unbound/unbound.conf
