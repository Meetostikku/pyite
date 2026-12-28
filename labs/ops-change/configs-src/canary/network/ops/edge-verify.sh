#!/bin/bash
# edge-verify.sh EDGE drained|restored: check that an edge router is in the state edge-drain.sh left it in.
#   drained:  EDGE's running configuration has bgp graceful-shutdown and max-metric router-lsa administrative, the
#             other edge reaches EDGE's ISP's customers through its own ISP, and EDGE's core leaves by the other
#             core (its default route's next hop)
#   restored: neither line, the other edge reaches them through EDGE again (next hop EDGE's loopback), and EDGE's
#             core leaves by EDGE
# It waits up to 2 minutes for BGP to settle. Exit 0 when the state is right, 1 when it isn't.
set -u
. "$(dirname "$0")/lib.sh"
usage() { echo "usage: $0 edge1|edge2 drained|restored" >&2; exit 2; }
edge=${1:-}; want=${2:-}
case $edge in edge1|edge2) ;; *) usage ;; esac
case $want in drained|restored) ;; *) usage ;; esac
o=$(other_edge "$edge"); p=$(isp_prefix "$edge")
c=$(core_of "$edge")
if [ "$want" = drained ]; then hop=$(isp_addr "$o"); exit_hop=$(other_core_addr "$edge"); else hop=$(loopback "$edge"); exit_hop=$(edge_addr_from_core "$edge"); fi

for i in $(seq 60); do
  conf=$(ssh -n "$edge" 'show running-config')
  g=$(grep -c '^ bgp graceful-shutdown$' <<<"$conf"); m=$(grep -c '^ max-metric router-lsa administrative$' <<<"$conf")
  best=$(best_hop "$o" "$p"); out=$(default_hop "$c")
  if [ "$want" = drained ]; then [ "$g" = 1 ] && [ "$m" = 1 ] && [ "$best" = "$hop" ] && [ "$out" = "$exit_hop" ] && ok=1 || ok=
  else [ "$g" = 0 ] && [ "$m" = 0 ] && [ "$best" = "$hop" ] && [ "$out" = "$exit_hop" ] && ok=1 || ok=; fi
  [ -n "$ok" ] && break
  sleep 2
done
echo "$edge: bgp graceful-shutdown $([ "$g" = 1 ] && echo on || echo off), ospf max-metric $([ "$m" = 1 ] && echo on || echo off)"
echo "$o: best path to $p via ${best:-nothing}"
echo "$c: default route via ${out:-nothing}"
if [ -n "$ok" ]; then echo "verify: $edge is $want"; exit 0; fi
echo "verify: $edge is NOT $want (wanted $o via $hop and $c via $exit_hop)"; exit 1
