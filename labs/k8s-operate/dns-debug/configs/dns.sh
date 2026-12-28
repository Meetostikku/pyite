#!/usr/bin/env bash
# dns: the resolver the nodes use for every name outside the cluster (192.168.1.53), standing in for the
# internet's DNS. Unbound answers the few public names the lab uses from its own data and NXDOMAIN for every
# other name (local-zone "." static), so no query leaves the lab. It logs every query it gets to
# /var/log/unbound.log, so you can count what reaches it.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.53/24 dev eth1
cat >/etc/pyite-unbound.conf <<'U'
server:
  interface: 192.168.1.53
  access-control: 0.0.0.0/0 allow
  do-ip6: no
  chroot: ""
  username: ""
  directory: "/etc/unbound"
  pidfile: "/run/pyite-unbound.pid"
  use-syslog: no
  logfile: "/var/log/unbound.log"
  log-queries: yes
  verbosity: 1
  local-zone: "." static
  local-data: "www.example.net. 300 IN A 203.0.113.80"
  local-data: "api.example.net. 300 IN A 203.0.113.81"
U
pgrep -f "unbound -c /etc/pyite-unbound.conf" >/dev/null || unbound -c /etc/pyite-unbound.conf
