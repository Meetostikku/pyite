#!/bin/sh
# Task 3: let the cloud's outbound endpoint ask, from its two addresses only
cat > /etc/unbound/conf.d/cloud-outbound.conf <<'CONF'
server:
  # vpc-app's outbound resolver endpoint (out-app), one address per zone
  access-control: 10.20.2.20/32 allow
  access-control: 10.20.3.20/32 allow
CONF
unbound-control -c /etc/unbound/unbound.conf reload
