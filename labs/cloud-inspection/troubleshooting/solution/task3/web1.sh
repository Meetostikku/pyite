#!/bin/sh
# Ticket 3: the cloud let the status page's connections through (the flow log says ACCEPT), but web1's own host
# firewall, from the hardening baseline, drops every TCP port it doesn't list. Allow the status page from vpc-app,
# ahead of the baseline's drop (insert puts the rule first in the chain).
nft list chain inet host input | grep -q "tcp dport 8080" || \
  nft insert rule inet host input ip saddr 10.40.0.0/16 tcp dport 8080 counter accept comment \"CHG-3112: the status page, from vpc-app\"
