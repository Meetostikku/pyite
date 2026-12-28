#!/usr/bin/env bash
# Task 5: Hubble's metrics. Every earlier state's file stays listed, plus the lab's own hubble-metrics.yaml; the
# agents restart (rollOutCiliumPods) and serve the metrics on port 9965. Then wait for scanner's next drops.
set -euo pipefail
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml \
  -f /root/k8s/hubble-metrics.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
for _ in $(seq 1 30); do
  p=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w2 -o name)
  kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg status 2>/dev/null | grep -q '^Hubble:.*Ok' && break; sleep 3
done
sleep 30   # a few rounds of scanner's requests, five seconds apart
# the restart emptied the ring buffers: Part 3's request once more, so its flows are there again (Task 3's check)
kubectl exec a -- wget -qO- -T 10 http://web >/dev/null
