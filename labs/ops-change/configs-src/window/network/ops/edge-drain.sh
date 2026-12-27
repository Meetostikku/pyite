#!/bin/bash
# edge-drain.sh EDGE drain|restore [--dry-run]: take an edge router's traffic away before work on it or its ISP
# circuit (drain), or give it back (restore). EDGE is edge1 or edge2.
#   drain:   1. BGP graceful shutdown (RFC 8326): the routes it sends carry GRACEFUL_SHUTDOWN, so its ISP and the
#               other edge prefer other paths
#            2. wait until the other edge reaches the ISP's customers through its own ISP
#            3. OSPF: max-metric (RFC 6987), so no path runs through it, and its default route offered at
#               metric 1000 instead of 1, so the cores leave by the other edge (max-metric alone doesn't move
#               them: the default starts at the edge itself, and a core's cost to reach it is the core's own link)
#   restore: the same in reverse: OSPF first, then BGP.
# --dry-run prints the commands without running them. Every command run is logged (ops/lib.sh).
set -u
. "$(dirname "$0")/lib.sh"
usage() { echo "usage: $0 edge1|edge2 drain|restore [--dry-run]" >&2; exit 2; }
edge=${1:-}; action=${2:-}; dry=${3:-}
case $edge in edge1|edge2) ;; *) usage ;; esac
case $action in drain|restore) ;; *) usage ;; esac
case $dry in ""|--dry-run) ;; *) usage ;; esac

bgp_on='configure terminal
router bgp 64500
 bgp graceful-shutdown'
bgp_off='configure terminal
router bgp 64500
 no bgp graceful-shutdown'
ospf_on='configure terminal
router ospf
 max-metric router-lsa administrative
 default-information originate always metric 1000'
ospf_off='configure terminal
router ospf
 no max-metric router-lsa administrative
 default-information originate always'

if [ "$action" = drain ]; then cmds=("$bgp_on" "$ospf_on"); else cmds=("$ospf_off" "$bgp_off"); fi
if [ -n "$dry" ]; then
  echo "Plan for $action $edge (dry run: nothing is changed):"
  for c in "${cmds[@]}"; do printf "ssh %s '%s'\n" "$edge" "$c"; done
  exit 0
fi

run ssh -n "$edge" "${cmds[0]}" || exit 1
if [ "$action" = drain ]; then
  o=$(other_edge "$edge"); p=$(isp_prefix "$edge"); want=$(isp_addr "$o")
  echo "waiting until $o reaches $p through its own ISP ($want)"
  for i in $(seq 60); do [ "$(best_hop "$o" "$p")" = "$want" ] && break; sleep 2; done
  [ "$(best_hop "$o" "$p")" = "$want" ] || { echo "$o still doesn't use $want for $p after 2 minutes"; exit 1; }
fi
run ssh -n "$edge" "${cmds[1]}" || exit 1
echo "$action $edge: done"
