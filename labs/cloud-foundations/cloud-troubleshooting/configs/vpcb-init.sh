#!/bin/sh
# vpcb: VPC B (10.30.0.0/16) and its route table, collapsed into one router, as platform-cloud-connect
# models a VPC. A packet may cross the peering connection only between the two peered VPCs.
ip route del default dev eth0 2>/dev/null || true
nft -f - <<'NFT'
table inet peering
delete table inet peering
table inet peering {
  set peering_links { type ifname; elements = { "eth2" } }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname @peering_links ip daddr != 10.30.0.0/16 counter drop comment "peering is not transitive: not for this VPC"
    oifname @peering_links ip saddr != 10.30.0.0/16 counter drop comment "peering is not transitive: not from this VPC"
  }
}
NFT
