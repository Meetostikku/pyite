#!/usr/bin/env bash
# Task 3: the BGP control plane's resources: each rack's nodes peer with their leaf, and announce their PodCIDR.
set -euo pipefail
kubectl apply -f /root/k8s/bgp.yaml >/dev/null
# a session the speaker opens itself can wait for its connect-retry timer (120 s) if the leaf wasn't ready
for _ in $(seq 1 90); do
  [ "$(cilium bgp peers 2>/dev/null | grep -c established)" -ge 3 ] && break; sleep 3
done
