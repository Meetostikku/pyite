#!/usr/bin/env bash
# Task 7: IPv4 BIG TCP on top of Task 6's state, the perf pods recreated (they get the new limits only when
# created), the agent's BIG TCP line, and a run.
set -euo pipefail
# Safe to re-apply: a run already saved is kept (repeating this upgrade later in the lab would undo later states).
[ "$(grep -cE 'bits/sec.*receiver' /root/run-bigtcp.txt 2>/dev/null)" -ge 3 ] && exit 0
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml -f /root/k8s/dp-bigtcp.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=450s >/dev/null
kubectl delete pod perf-client perf-server --wait=true >/dev/null
kubectl apply -f /root/k8s/perf.yaml >/dev/null
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client --timeout=300s >/dev/null
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
kubectl -n kube-system exec "$a" -c cilium-agent -- cilium-dbg status | grep 'BIG TCP' >/root/run-bigtcp.txt || true
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c "$s" -n 200M; done >>/root/run-bigtcp.txt   # three runs, one after the other
