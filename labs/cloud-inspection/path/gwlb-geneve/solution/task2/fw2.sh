#!/bin/bash
# Task 2: fw2's own policy for what the gateway load balancer sends it in Geneve (gnv0, which the appliance's start script builds as
# the appliance vendor's gateway load balancer support would): new HTTP connections to web1 pass, SSH to web1 is
# dropped, each with a counter. Made again from scratch, so the script can run twice; table inet fw's stateful
# rules still run before it.
nft -f /dev/stdin <<'NFT'
table inet gwlb
delete table inet gwlb
table inet gwlb {
  chain forward {
    type filter hook forward priority filter + 1; policy accept;
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 80 ct state new counter accept comment "the payment pages, through the gateway load balancer"
    iifname "gnv0" ip daddr 10.30.1.10 tcp dport 22 counter drop comment "no SSH to web1 through the gateway load balancer"
  }
}
NFT
