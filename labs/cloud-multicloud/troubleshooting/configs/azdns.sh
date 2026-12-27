#!/bin/bash
# azdns: Azure's DNS for vnet-hub, BUILT BY HAND (Azure DNS Private Resolver isn't in this lab). It plays two
# things with one Unbound:
# - 168.63.129.16, the address where Azure answers the DNS queries of every VM in a virtual network that uses
#   Azure-provided DNS (azvm asks it; azgw routes it here);
# - the private resolver dnspr-hub's outbound endpoint, 10.30.2.4 in its own subnet dns-outbound (10.30.2.0/24),
#   with the DNS forwarding ruleset rs-hub linked to vnet-hub: queries for a rule's domain leave by the outbound
#   endpoint, from 10.30.2.4, to the rule's target servers. Everything else is "Azure DNS" (no Internet here).
# The ruleset is /etc/unbound/ruleset-rs-hub.conf: one forward-zone per rule, as the portal lists them.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.eth1.disable_ipv6=1
ip link set eth1 mtu 1500 up
ip addr replace 10.30.2.4/24 dev eth1
ip addr replace 168.63.129.16/32 dev lo
ip route replace default via 10.30.2.1 dev eth1
mkdir -p /etc/unbound
cat > /etc/unbound/unbound.conf <<'CONF'
server:
  # answers azvm and the rest of vnet-hub at Azure's DNS address
  interface: 168.63.129.16
  access-control: 10.30.0.0/16 allow
  # forwarded queries leave from the outbound endpoint's address
  outgoing-interface: 10.30.2.4
  module-config: "iterator"
  do-ip6: no
  username: ""
  chroot: ""
  use-syslog: no
  logfile: /var/log/unbound.log
  verbosity: 1
  log-queries: yes
  log-replies: yes
  log-servfail: yes
  # this lab's values: forget an answer or a failure quickly, so a fix shows within seconds
  cache-max-ttl: 30
  cache-max-negative-ttl: 10
  infra-host-ttl: 30
include: /etc/unbound/ruleset-rs-hub.conf
CONF
cat > /etc/unbound/ruleset-rs-hub.conf <<'CONF'
# DNS forwarding ruleset rs-hub (dnspr-hub, outbound endpoint out-hub 10.30.2.4), linked to vnet-hub
# rule kestrel-internal: domain kestrel.internal., state Enabled, target DNS server 192.168.20.35:53
# (change NET-2291: "forward kestrel.internal to the data center's DNS server")
forward-zone:
  name: "kestrel.internal."
  forward-addr: 192.168.20.35@53
CONF
pkill unbound 2>/dev/null; for i in $(seq 50); do pgrep -x unbound >/dev/null || break; sleep 0.2; done
unbound -c /etc/unbound/unbound.conf
