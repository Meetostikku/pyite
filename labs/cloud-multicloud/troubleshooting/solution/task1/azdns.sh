#!/bin/sh
# Ticket 1: the forwarding ruleset's rule for kestrel.internal targets 192.168.20.35, where no DNS server is; the
# data center's DNS server, dns1, is 192.168.20.53. Point the rule at it and start the resolver again, so it forgets
# the dead server and the failures it has cached.
sed -i 's/forward-addr: 192\.168\.20\.35@53/forward-addr: 192.168.20.53@53/; s/target DNS server 192\.168\.20\.35:53/target DNS server 192.168.20.53:53/' \
  /etc/unbound/ruleset-rs-hub.conf
pkill unbound 2>/dev/null
for i in $(seq 20); do pgrep unbound >/dev/null || break; sleep 0.2; done
unbound -c /etc/unbound/unbound.conf
