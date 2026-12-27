#!/usr/bin/env bash
# Task 1: VXLAN, then Geneve. Each capture runs on spine1 (applied after cp: nodes go in name order), so cp
# starts a ping in the background that spans both: 25 s of VXLAN, the switch to Geneve, then 40 s more.
set -euo pipefail
# Safe to re-apply: once the tunnel is Geneve or routing is native, switching back would undo later tasks.
c=$(kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.tunnel-protocol} {.data.routing-mode}')
case "$c" in geneve*|*native) exit 0 ;; esac
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
setsid nohup sh -c "kubectl exec a -- ping -c 25 $b >/dev/null 2>&1
  helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
    -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
    kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
  kubectl exec a -- ping -c 40 $b >/dev/null 2>&1" >/var/log/pyite-routing-task1.log 2>&1 </dev/null &
