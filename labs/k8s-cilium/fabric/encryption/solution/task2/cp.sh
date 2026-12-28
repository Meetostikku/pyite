#!/usr/bin/env bash
# Task 2: WireGuard. Every earlier state's file stays listed; the agents make their keys when they start.
set -euo pipefail
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml -f /root/k8s/hubble-metrics.yaml \
  -f /opt/pyite/cilium/wireguard.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
sleep 10
