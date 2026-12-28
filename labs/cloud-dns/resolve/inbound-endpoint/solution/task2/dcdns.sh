#!/bin/sh
# Task 2: a conditional forwarder on the data center's server: cloud.corp.example goes to the inbound endpoint
cat > /etc/unbound/conf.d/cloud-inbound.conf <<'CONF'
server:
  # the private zone has no DNSSEC signatures to check
  domain-insecure: "cloud.corp.example."
forward-zone:
  name: "cloud.corp.example."
  forward-addr: 10.20.2.10
  forward-addr: 10.20.3.10
CONF
unbound-control -c /etc/unbound/unbound.conf reload
