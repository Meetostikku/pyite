#!/usr/bin/env bash
# ns1: BIND (named), authoritative for the zone example, on the services LAN behind leaf2. CoreDNS in the
# cluster forwards the zone to it (cp.sh writes the coredns-custom ConfigMap). No recursion: it answers for example only.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.30.53/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.30.1
ip route replace 10.0.0.0/8 via 192.168.30.1
mkdir -p /var/bind/pri /var/run/named
cat >/etc/bind/named.conf <<'CONF'
options {
  directory "/var/bind";
  listen-on { 192.168.30.53; };
  listen-on-v6 { none; };
  recursion no;
  pid-file "/var/run/named/named.pid";
};
zone "example" {
  type primary;
  file "/var/bind/pri/example.zone";
};
CONF
cat >/var/bind/pri/example.zone <<'ZONE'
$TTL 60
@       IN SOA ns1.example. hostmaster.example. 1 3600 600 86400 60
@       IN NS  ns1.example.
ns1     IN A   192.168.30.53
repo    IN A   192.168.20.100
mirror  IN A   192.168.20.101
files   IN A   192.168.20.100
ZONE
chown -R named:named /var/bind/pri /var/run/named
pgrep -x named >/dev/null || named -u named -c /etc/bind/named.conf
