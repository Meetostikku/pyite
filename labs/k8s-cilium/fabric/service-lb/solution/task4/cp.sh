#!/usr/bin/env bash
# Task 4: Maglev backend selection. helm upgrade keeps the base values and adds this state's file; rollOutCiliumPods in
# the base values restarts the agents when their configuration changes.
set -euo pipefail
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system \
  -f /opt/pyite/cilium-values.yaml -f /opt/pyite/cilium/maglev.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
