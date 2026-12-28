#!/usr/bin/env bash
# Task 1: each node peers with its own leaf instead of the route reflector. The pool has had no
# encapsulation since the encap step: the fabric now carries every node's pod blocks itself.
set -euo pipefail
calicoctl delete bgppeer peer-with-route-reflectors >/dev/null
calicoctl patch node cp -p '{"spec":{"bgp":{"routeReflectorClusterID":""}}}' >/dev/null
kubectl label node cp route-reflector- >/dev/null
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: rack1-leaf
spec:
  nodeSelector: topology.kubernetes.io/zone == 'rack1'
  peerIP: 192.168.1.1
  asNumber: 65101
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata:
  name: rack2-leaf
spec:
  nodeSelector: topology.kubernetes.io/zone == 'rack2'
  peerIP: 192.168.2.1
  asNumber: 65102
Y
sleep 15
