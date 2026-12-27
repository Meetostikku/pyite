#!/bin/bash
# pubdns: the lab's stand-in for the Internet's DNS, condensed into one Unbound with static data: the public zone
# example.com (Kestrel Water's web site), and the public names of the two cloud services. Every other name is
# NXDOMAIN ("no such name"): nothing in the lab reaches the real Internet. The cloud's resolvers reach it on the
# provider network (10.250.0.53); the data center reaches it across the Internet (203.0.113.53).
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1 net.ipv6.conf.eth2.disable_ipv6=1
ip addr replace 10.250.0.53/24 dev eth1
ip addr replace 203.0.113.53/31 dev eth2
ip link set eth1 mtu 1500 up
ip link set eth2 mtu 1500 up
ip route replace default via 203.0.113.52 dev eth2
mkdir -p /etc/unbound
cat > /etc/unbound/pubdns.conf <<'CONF'
server:
  interface: 10.250.0.53
  interface: 203.0.113.53
  interface: 127.0.0.1
  access-control: 0.0.0.0/0 allow
  username: ""
  chroot: ""
  directory: "/etc/unbound"
  pidfile: "/run/unbound-pubdns.pid"
  logfile: "/var/log/unbound.log"
  log-queries: yes
  do-ip6: no
  # the whole Internet, as far as this lab goes: only the names below exist
  local-zone: "." static
  local-data: "example.com. 300 IN SOA ns1.example.com. hostmaster.example.com. 1 3600 600 86400 300"
  local-data: "example.com. 300 IN NS ns1.example.com."
  local-data: "ns1.example.com. 300 IN A 203.0.113.53"
  local-data: "portal.example.com. 300 IN A 203.0.113.80"
  local-data: "www.example.com. 300 IN A 203.0.113.81"
  local-data: "s3.us-east-1.amazonaws.com. 300 IN A 198.18.10.10"
  local-data: "monitoring.us-east-1.amazonaws.com. 300 IN A 198.18.20.10"
remote-control:
  control-enable: yes
  control-interface: 127.0.0.1
  control-use-cert: no
CONF
unbound -c /etc/unbound/pubdns.conf
