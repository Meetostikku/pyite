#!/usr/bin/env bash
# Task 6: web-lb only from the nodes with a web pod. With externalTrafficPolicy Local the agents without a
# local endpoint (cp, w1) withdraw 198.51.100.10/32; wait until only one node still advertises it.
set -euo pipefail
kubectl patch svc web-lb -p '{"spec":{"externalTrafficPolicy":"Local"}}' >/dev/null
for _ in $(seq 1 60); do
  [ "$(cilium bgp routes advertised ipv4 unicast 2>/dev/null </dev/null | grep -c '198\.51\.100\.10/32')" = 1 ] && break; sleep 2
done
sleep 3   # the leaves process the withdrawals
