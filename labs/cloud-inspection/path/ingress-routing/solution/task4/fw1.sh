#!/bin/sh
# Task 4: the appliance's own policy for what the Internet sends web1, in a table of its own (made again from
# scratch, so the script can run twice): new HTTP connections pass, SSH is dropped, each with a counter. It
# runs next to table inet fw, whose stateful rules still drop what has no connection.
nft -f /dev/stdin <<'NFT'
table inet web
delete table inet web
table inet web {
  chain forward {
    type filter hook forward priority filter + 1; policy accept;
    iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 80 ct state new counter accept comment "the payment pages, from the Internet"
    iifname "eth2" ip saddr != 10.0.0.0/8 ip daddr 10.30.1.10 tcp dport 22 counter drop comment "no SSH to web1 from the Internet"
  }
}
NFT
