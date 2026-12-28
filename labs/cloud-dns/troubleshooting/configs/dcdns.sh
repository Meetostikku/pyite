#!/bin/bash
# dcdns: the data center's DNS server (192.168.20.53), which Kestrel Water runs itself. NSD is authoritative for the
# data center's zone corp.example (on 127.0.0.1 port 5353); Unbound in front of it answers the data center's machines,
# sends corp.example to NSD and every other name to the Internet's DNS (203.0.113.53). Your changes go in
# /etc/unbound/conf.d/ (one file each, loaded with unbound-control reload): the cloud's endpoints are there.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 192.168.20.53/24 dev eth1
ip route replace default via 192.168.20.1 dev eth1
printf 'nameserver 127.0.0.1\n' > /etc/resolv.conf
mkdir -p /etc/nsd /var/lib/nsd /etc/unbound/conf.d
cat > /etc/nsd/corp.example.zone <<'ZONE'
$ORIGIN corp.example.
$TTL 300
@      IN SOA dcdns.corp.example. hostmaster.corp.example. 1 3600 600 86400 300
@      IN NS  dcdns.corp.example.
dcdns  IN A   192.168.20.53
db     IN A   192.168.10.20
lan1   IN A   192.168.10.10
ZONE
cat > /etc/nsd/nsd.conf <<'CONF'
server:
  ip-address: 127.0.0.1@5353
  username: ""
  zonesdir: "/etc/nsd"
  database: ""
  pidfile: "/run/nsd.pid"
  logfile: "/var/log/nsd.log"
zone:
  name: corp.example
  zonefile: corp.example.zone
CONF
nsd -c /etc/nsd/nsd.conf
printf '# one file per change; Unbound reads them at start and on unbound-control reload\n' > /etc/unbound/conf.d/00-readme.conf
cat > /etc/unbound/conf.d/cloud-outbound.conf <<'CONF'
server:
  # vpc-app's outbound resolver endpoint (out-app), one address per zone
  access-control: 10.20.2.20/32 allow
  access-control: 10.20.3.20/32 allow
CONF
cat > /etc/unbound/conf.d/cloud-inbound.conf <<'CONF'
server:
  # the private zone has no DNSSEC signatures to check
  domain-insecure: "cloud.corp.example."
forward-zone:
  name: "cloud.corp.example."
  forward-addr: 10.20.2.10
  forward-addr: 10.20.3.10
CONF
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  interface: 192.168.20.53
  interface: 127.0.0.1
  # who may ask: the data center's own networks
  access-control: 127.0.0.0/8 allow
  access-control: 192.168.0.0/16 allow
  username: ""
  chroot: ""
  directory: "/etc/unbound"
  pidfile: "/run/unbound.pid"
  logfile: "/var/log/unbound.log"
  log-queries: yes
  do-ip6: no
  do-not-query-localhost: no
  # a server that stopped answering is tried again on the next query, not left "down" for 15 minutes
  # (unbound.conf(5): infra-keep-probing, infra-host-ttl)
  infra-keep-probing: yes
  infra-host-ttl: 60
  # the data center's own zone lives in NSD, on this machine
  local-zone: "corp.example." nodefault
  domain-insecure: "corp.example."
  include: "/etc/unbound/conf.d/*.conf"
stub-zone:
  name: "corp.example."
  stub-addr: 127.0.0.1@5353
# every other name: the Internet's DNS
forward-zone:
  name: "."
  forward-addr: 203.0.113.53
remote-control:
  control-enable: yes
  control-interface: 127.0.0.1
  control-use-cert: no
CONF
unbound -c /etc/unbound/unbound.conf
