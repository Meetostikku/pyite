#!/usr/bin/env bash
# Task 4: west's echo pods accept port 3000 only from the shop's client pods of east and west.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: echo-from-clients, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: echo}}
  ingress:
    - fromEndpoints:
        - matchLabels: {app: client, io.cilium.k8s.policy.cluster: east}
        - matchLabels: {app: client, io.cilium.k8s.policy.cluster: west}
      toPorts: [{ports: [{port: "3000", protocol: TCP}]}]
Y
