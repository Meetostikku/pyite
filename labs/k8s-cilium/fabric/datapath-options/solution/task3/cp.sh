#!/usr/bin/env bash
# Task 3: netkit. An agent in netkit mode refuses to start while its node has pods with veth devices (it names
# them in its log), so every pod on the pod network goes first: Deployments to 0 replicas, single pods deleted,
# then a wait until each agent holds only its node's own endpoints (host and health). Then the upgrade, then the
# pods come back with netkit devices, and a run. On a loaded machine a pod can outlive the wait: an agent that
# names one in its log gets it deleted, and starts again.
set -euo pipefail
# Safe to re-apply: a run already saved is kept (repeating this upgrade later in the lab would undo later states).
[ "$(grep -cE 'bits/sec.*receiver' /root/run-netkit.txt 2>/dev/null)" -ge 3 ] && exit 0
# A trace of every step goes to /var/log/pyite-netkit.log, for reading when the switch takes long.
exec 2>>/var/log/pyite-netkit.log; set -x
O=/opt/pyite/cilium
agents() { kubectl -n kube-system get pod -l k8s-app=cilium -o name; }
kubectl get deploy -A -o json | jq -r '.items[] | select(.spec.template.spec.hostNetwork != true)
  | "\(.metadata.namespace) \(.metadata.name) \(.spec.replicas)"' >/root/deploys.txt
while read -r ns n r; do kubectl -n "$ns" scale deploy "$n" --replicas=0 >/dev/null; done </root/deploys.txt
kubectl get pods -A -o json | jq -r '.items[] | select(.spec.hostNetwork != true and .metadata.ownerReferences == null)
  | "\(.metadata.namespace) \(.metadata.name)"' | while read -r ns n; do kubectl -n "$ns" delete pod "$n" --wait=false >/dev/null || true; done
for _ in $(seq 1 100); do
  left=0
  for p in $(agents); do
    c=$(kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg endpoint list -o json 2>/dev/null \
      | jq '[.[] | select((.status.identity.id // 0) != 1 and (.status.identity.id // 0) != 4)] | length' 2>/dev/null || echo 1)
    left=$((left + c))
  done
  [ "$left" = 0 ] && break; sleep 3
done
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
for _ in $(seq 1 40); do
  kubectl -n kube-system rollout status ds/cilium --timeout=10s >/dev/null 2>&1 && break
  for p in $(agents); do
    kubectl -n kube-system logs "$p" -c cilium-agent --previous --tail=50 2>/dev/null \
      | grep -o 'Affected endpoints: [^.]*' | tail -1 | tr ',' '\n' | grep -oE '[a-z0-9-]+/[a-z0-9.-]+' \
      | while read -r pod; do kubectl -n "${pod%/*}" delete pod "${pod#*/}" --grace-period=0 --force >/dev/null 2>&1 || true; done \
      || true   # no previous log, or no pods named: grep finds nothing
  done
  sleep 5
done
kubectl -n kube-system rollout status ds/cilium --timeout=120s >/dev/null
while read -r ns n r; do kubectl -n "$ns" scale deploy "$n" --replicas="$r" >/dev/null; done </root/deploys.txt
kubectl apply -f /root/k8s/pods.yaml -f /root/k8s/scanner.yaml -f /root/k8s/perf.yaml >/dev/null
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client pod/a pod/b --timeout=300s >/dev/null
while read -r ns n r; do kubectl -n "$ns" rollout status deploy "$n" --timeout=300s >/dev/null; done </root/deploys.txt
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c "$s" -n 200M; done >/root/run-netkit.txt   # three runs, one after the other
