#!/bin/sh
# vpcb: VPC B (10.2.0.0/16) and its route table, collapsed into one router.
# Peering is enforced here the way the cloud enforces it: a packet may cross a peering connection
# only if it comes from one of the two peered VPCs and goes to the other one.
ip route del default dev eth0 2>/dev/null || true
nft -f - <<'NFT'
table inet peering
delete table inet peering
table inet peering {
  set peering_links { type ifname; elements = { "eth2", "eth3" } }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname @peering_links ip daddr != 10.2.0.0/16 counter drop comment "peering is not transitive: not for this VPC"
    oifname @peering_links ip saddr != 10.2.0.0/16 counter drop comment "peering is not transitive: not from this VPC"
  }
}
NFT
