#!/usr/bin/env bash
# corp: the company's own DNS server for corp.example (192.168.1.54), which only it knows. Unbound answers the
# zone's names from its own data and NXDOMAIN for every other name. It logs every query to /var/log/unbound.log.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.54/24 dev eth1
cat >/etc/pyite-unbound.conf <<'U'
server:
  interface: 192.168.1.54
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
  local-data: "intranet.corp.example. 300 IN A 10.20.0.80"
  local-data: "wiki.corp.example. 300 IN A 10.20.0.81"
U
pgrep -f "unbound -c /etc/pyite-unbound.conf" >/dev/null || unbound -c /etc/pyite-unbound.conf
