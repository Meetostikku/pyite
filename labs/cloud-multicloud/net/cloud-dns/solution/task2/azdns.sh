#!/bin/bash
# Task 2, the Azure side: dnspr-hub's inbound endpoint, 10.30.3.4 in the subnet dns-inbound, which answers as Azure
# DNS does for vnet-hub; only the AWS outbound endpoint's two addresses may ask it
ip addr replace 10.30.3.4/24 dev eth1
cat > /etc/unbound/dnspr-hub/inbound.conf <<'CONF'
# inbound endpoint in-hub: 10.30.3.4 in the subnet dns-inbound
server:
  interface: 10.30.3.4
  access-control: 10.20.2.20/32 allow
  access-control: 10.20.3.20/32 allow
CONF
azdns-apply
