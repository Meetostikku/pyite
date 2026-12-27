#!/usr/bin/env bash
# Task 4: DSR for NodePort and LoadBalancer traffic from outside (dispatch: the IP option, native routing).
# Return only when every agent reports DSR, so spine1's capture (solved after cp) sees DSR only.
set -euo pipefail
O=/opt/pyite/cilium
# In DSR mode web sees client's own address (world), which web-80-only (cluster only) doesn't allow.
cat >/root/k8s/web-from-client.yaml <<'PYITE_EOF'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata:
  name: web-from-client
  namespace: default
spec:
  endpointSelector:
    matchLabels: {app: web}
  ingress:
  - fromCIDR: [192.168.20.0/24]
    toPorts:
    - ports: [{port: "80", protocol: TCP}]
PYITE_EOF
kubectl apply -f /root/k8s/web-from-client.yaml >/dev/null
# Safe to re-apply: with DSR already configured, the upgrade below would undo Tasks 5-8's states.
[ "$(kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.bpf-lb-mode}')" = dsr ] && exit 0
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f $O/maglev.yaml -f $O/geneve.yaml -f $O/native.yaml -f /root/k8s/hubble-metrics.yaml -f $O/wireguard.yaml -f $O/dp-netkit.yaml \
  -f $O/dp-dsr.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=900s >/dev/null
for _ in $(seq 1 60); do
  n=0
  for p in $(kubectl -n kube-system get pod -l k8s-app=cilium -o name); do
    kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg status --verbose 2>/dev/null | grep -qE '^[[:space:]]+Mode:[[:space:]]+DSR' && n=$((n + 1))
  done
  [ "$n" -ge 3 ] && break
  sleep 5
done
sleep 5   # connections opened before the switch have ended (each request is one short connection)
