#!/usr/bin/env bash
# Task 1: install Cilium with Helm, offline: the chart and the values file are in the node image, the images
# come from the lab registry node reg (containerd mirrors quay.io to it).
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the API and all three nodes
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break; sleep 2; done
helm status cilium -n kube-system >/dev/null 2>&1 ||
  helm install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml >/dev/null
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
kubectl -n kube-system rollout status deploy/hubble-relay deploy/hubble-ui --timeout=300s >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=300s >/dev/null
