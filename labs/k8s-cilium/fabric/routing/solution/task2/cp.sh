#!/usr/bin/env bash
# Task 2: native routing (and the BGP control plane, configured in Task 3). Every earlier state's file stays
# listed, so the values add up. The operator runs the BGP control plane's cluster-wide part: restart it too.
set -euo pipefail
for _ in $(seq 1 90); do pgrep -f "cilium/geneve.yaml" >/dev/null || break; sleep 5; done   # Task 1's switch, if still running
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout restart deploy/cilium-operator >/dev/null
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
kubectl -n kube-system rollout status deploy/cilium-operator --timeout=300s >/dev/null
