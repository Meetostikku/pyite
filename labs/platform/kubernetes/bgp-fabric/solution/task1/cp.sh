#!/usr/bin/env bash
# Task 1: install MetalLB and point each node's speaker at its own leaf (AS 64512 for the cluster).
set -euo pipefail
# `labctl start --solved` runs this right after deploy (#475): wait up to 100 s for the three nodes to
# register and go Ready first.
for _ in $(seq 1 50); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=100s >/dev/null
kubectl apply -f /opt/pyite/metallb-native.yaml >/dev/null
kubectl -n metallb-system rollout status deployment/controller --timeout=120s >/dev/null
kubectl -n metallb-system rollout status daemonset/speaker --timeout=120s >/dev/null
# the controller's admission webhook must answer before MetalLB accepts its own objects
for i in $(seq 1 30); do
  kubectl apply -f - <<'YAML' >/dev/null 2>&1 && break
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata:
  name: leaf1
  namespace: metallb-system
spec:
  myASN: 64512
  peerASN: 65101
  peerAddress: 192.168.1.1
  nodeSelectors:
    - matchLabels: {topology.kubernetes.io/zone: rack1}
---
apiVersion: metallb.io/v1beta2
kind: BGPPeer
metadata:
  name: leaf2
  namespace: metallb-system
spec:
  myASN: 64512
  peerASN: 65102
  peerAddress: 192.168.2.1
  nodeSelectors:
    - matchLabels: {topology.kubernetes.io/zone: rack2}
YAML
  sleep 2
done
kubectl -n metallb-system get bgppeer leaf1 leaf2 >/dev/null
