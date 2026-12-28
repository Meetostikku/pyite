#!/bin/sh
# Task 3: dcdns answers queries from Google Cloud's forwarding source range
cat > /etc/unbound/conf.d/cloud-google.conf <<'CONF'
server:
  access-control: 35.199.192.0/19 allow
CONF
unbound-control -c /etc/unbound/unbound.conf reload
