# Task 1: the PoP's resolver. Unbound answers the branches (10.0.0.0/8) on 10.255.53.2 and sends every question it
# can't answer from its cache to the lab's DNS server; it logs each query with the address that asked.
mkdir -p /etc/unbound/unbound.conf.d /etc/unbound/rpz
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 10.255.53.2
  interface: 127.0.0.1
  do-ip6: no
  access-control: 10.0.0.0/8 allow
  access-control: 127.0.0.0/8 allow
  username: ""
  chroot: ""
  pidfile: "/run/unbound.pid"
  use-syslog: no
  logfile: "/var/log/unbound.log"
  log-queries: yes
  verbosity: 1
  cache-max-ttl: 60
  cache-max-negative-ttl: 10
include: "/etc/unbound/unbound.conf.d/*.conf"
forward-zone:
  name: "."
  forward-addr: 192.0.2.53
CONF
unbound-checkconf /etc/unbound/unbound.conf
pkill -x unbound 2>/dev/null; for _ in $(seq 20); do pgrep -x unbound >/dev/null || break; sleep 0.3; done
unbound -c /etc/unbound/unbound.conf
