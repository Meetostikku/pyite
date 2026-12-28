#!/usr/bin/env bash
# Task 2: make cp a route reflector and peer every node with it (the full mesh still runs alongside).
set -euo pipefail
calicoctl patch node cp -p '{"spec":{"bgp":{"routeReflectorClusterID":"244.0.0.1"}}}' >/dev/null
kubectl label node cp route-reflector=true --overwrite >/dev/null
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: peer-with-route-reflectors
spec:
  nodeSelector: all()
  peerSelector: route-reflector == 'true'
Y
