#!/bin/sh
# isp1, isp2: the providers. Not Copperleaf's: no address on the ops LAN, no login for Copperleaf; their routers are
# here so BGP, the customers behind them and the path between the two providers are real.
ip route del default dev eth0 2>/dev/null
mkdir -p /var/log/frr && chown frr:frr /var/log/frr && chmod 775 /var/log/frr
# isp1's peering with isp2 is congested toward isp2's customers (192.0.2.0/24): a quarter of those packets are
# dropped (nftables, in isp1's forwarding path). Copperleaf's traffic never goes that way while both edges are up and
# the routing is as designed; nothing on Copperleaf's side shows it.
if [ "$(hostname)" = isp1 ]; then
  nft -f - <<'NFT'
table inet isp-peering {
  chain forward {
    type filter hook forward priority 0; policy accept;
    oifname "eth2" ip daddr 192.0.2.0/24 numgen random mod 100 < 25 drop
  }
}
NFT
fi
true
