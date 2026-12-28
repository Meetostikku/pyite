#!/bin/bash
# Task 1, the Azure side: dnspr-hub's outbound endpoint (10.30.2.4) and the forwarding ruleset rs-hub, linked to
# vnet-hub, with one rule: aws.kestrel.internal goes to the AWS inbound endpoint's two addresses
cat > /etc/unbound/dnspr-hub/outbound.conf <<'CONF'
# outbound endpoint out-hub: forwarded queries leave from 10.30.2.4, in the subnet dns-outbound
server:
  outgoing-interface: 10.30.2.4
# DNS forwarding ruleset rs-hub, linked to vnet-hub; rule aws: domain aws.kestrel.internal., state Enabled
forward-zone:
  name: "aws.kestrel.internal."
  forward-addr: 10.20.2.10@53
  forward-addr: 10.20.3.10@53
CONF
azdns-apply
