#!/usr/bin/env bash
# Task 8: try XDP acceleration for NodePort and LoadBalancer traffic on top of Task 7's state, save what w1's
# agent logs about XDP, then upgrade back without it (loadBalancer.acceleration back to its default, disabled)
# and wait until every agent is Running and Ready again, whatever the attempt did.
set -uo pipefail
# Safe to re-apply: once tried, the result stays in /root/run-xdp.txt.
[ -s /root/run-xdp.txt ] && exit 0
O=/opt/pyite/cilium
V=(-f /opt/pyite/cilium-values.yaml -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml
   -f $O/dp-netkit.yaml -f $O/dp-dsr.yaml -f $O/dp-bwm.yaml -f /root/k8s/dp-bigtcp.yaml)
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system "${V[@]}" -f /root/k8s/dp-xdp.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout
logs() {   # w1's agent: the running container's log and, after a restart, the previous one's
  local a; a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name | head -n 1)
  { kubectl -n kube-system logs "$a" -c cilium-agent --previous --tail=400 2>/dev/null
    kubectl -n kube-system logs "$a" -c cilium-agent --tail=400 2>/dev/null; } | grep -iE 'xdp' | tail -n 8
}
# up to 300 s for w1's agent to log the refusal itself; other XDP lines come earlier (#1992)
for _ in $(seq 1 60); do
  case $(logs) in *'out of range'*) break ;; esac   # no grep -q in a pipe under pipefail (#1973)
  sleep 5
done
{ logs
  a=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name | head -n 1)
  kubectl -n kube-system exec "$a" -c cilium-agent -- cilium-dbg status --verbose 2>/dev/null </dev/null | grep -i 'XDP'
} >/root/run-xdp.txt
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system "${V[@]}" >/dev/null
sleep 10
kubectl -n kube-system rollout status ds/cilium --timeout=330s >/dev/null
kubectl -n kube-system wait --for=condition=Ready pod -l k8s-app=cilium --timeout=60s >/dev/null
