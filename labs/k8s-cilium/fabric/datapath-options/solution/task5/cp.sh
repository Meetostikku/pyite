#!/usr/bin/env bash
# Task 5: the bandwidth manager on, perf-client again with its egress annotation, then read what the agent did.
# The bandwidth manager needs sysctls of the host's initial network namespace (net.core.default_qdisc); these
# nodes are containers with their own namespaces, so the agent logs a warning and disables the feature.
set -euo pipefail
O=/opt/pyite/cilium
# Safe to re-apply: once the bandwidth manager is in the config, this upgrade would undo Tasks 6-8's states.
[ "$(kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.enable-bandwidth-manager}')" = true ] && exit 0
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=900s >/dev/null
kubectl delete pod perf-client --wait=true >/dev/null
kubectl apply -f /root/k8s/perf-limited.yaml >/dev/null
kubectl wait --for=condition=Ready pod/perf-client --timeout=300s >/dev/null
