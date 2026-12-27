#!/usr/bin/env bash
# Task 3: the same pings again, now through WireGuard, for spine1's second capture.
# Wait until each side's agent lists the other pod among a peer's allowed IPs and no endpoint is
# still regenerating after the restart: before then the pings can still leave in the clear.
set -euo pipefail
a=$(kubectl get pod a -o jsonpath='{.status.podIP}')
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
agent() { kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName="$1" -o name; }
ready() {  # node, remote pod IP; read whole outputs first: grep -q on a pipe trips pipefail
  local p info eps
  p=$(agent "$1")
  why="$1: debuginfo failed"
  info=$(kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg debuginfo --output json 2>/dev/null) || return 1
  why="$1: endpoint list failed"
  eps=$(kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg endpoint list 2>/dev/null) || return 1
  why="$1: no peer lists $2/32"
  grep -qF "\"$2/32\"" <<<"$info" || return 1
  why="$1: an endpoint is still regenerating"
  ! grep -qE 'regenerating|waiting-for-identity|waiting-to-regenerate' <<<"$eps"
}
why=; for i in $(seq 1 90); do
  if ready w1 "$b" && ready w2 "$a"; then break; fi
  [ "$i" -eq 90 ] && { echo "WireGuard never carried pods a and b ($why)" >&2; exit 1; }
  sleep 2
done
sleep 3
setsid nohup kubectl exec a -- ping -c 40 "$b" >/dev/null 2>&1 </dev/null &
