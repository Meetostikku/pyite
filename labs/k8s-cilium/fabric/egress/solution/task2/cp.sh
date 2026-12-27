#!/usr/bin/env bash
# Task 2: the egress gateway on. Every earlier state's file stays listed, plus the lab's egress-values.yaml; the
# agents restart (rollOutCiliumPods), and the operator, which the feature also needs (it registers the
# CiliumEgressGatewayPolicy resource), is restarted by hand. The operator goes first: the whole solution must fit
# labctl's 600 s for one script, and the agents' rollout is the slow part.
set -euo pipefail
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml \
  -f /root/k8s/egress-values.yaml >/dev/null
kubectl -n kube-system rollout restart deploy/cilium-operator >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=450s >/dev/null
kubectl -n kube-system rollout status deploy/cilium-operator --timeout=60s >/dev/null
