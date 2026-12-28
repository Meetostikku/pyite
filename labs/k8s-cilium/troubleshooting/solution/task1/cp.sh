#!/usr/bin/env bash
# Ticket 1: rack 2's CiliumBGPClusterConfig selected zone "rack-2", a label no node has, so w2 never peered and
# nobody learned its pod range. Select rack2, as w2's label says.
set -euo pipefail
for _ in $(seq 1 300); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
kubectl patch ciliumbgpclusterconfig rack2 --type merge \
  -p '{"spec":{"nodeSelector":{"matchLabels":{"topology.kubernetes.io/zone":"rack2"}}}}' >/dev/null
for _ in $(seq 1 90); do [ "$(cilium bgp peers 2>/dev/null | grep -c established)" -ge 3 ] && break; sleep 3; done
