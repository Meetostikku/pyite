#!/usr/bin/env bash
# Task 6: WireGuard off (wireguard.yaml left out), as BIG TCP requires, and a run on the same pods without it.
set -euo pipefail
# Safe to re-apply: a run already saved is kept (repeating this upgrade later in the lab would undo later states).
[ "$(grep -cE 'bits/sec.*receiver' /root/run-plain.txt 2>/dev/null)" -ge 3 ] && exit 0
O=/opt/pyite/cilium
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=450s >/dev/null
a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
for _ in $(seq 1 30); do
  kubectl -n kube-system exec "$a" -c cilium-agent -- cilium-dbg status 2>/dev/null | grep -qE '^Encryption:\s+Disabled' && break; sleep 3
done
kubectl -n kube-system exec "$a" -c cilium-agent -- cilium-dbg status | grep '^Encryption' >/root/run-plain.txt
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c "$s" -n 200M; done >>/root/run-plain.txt   # three runs, one after the other
