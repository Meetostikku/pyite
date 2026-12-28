#!/usr/bin/env bash
# Task 2: the pricing team's policy admitted only pods of its own namespace. Requests through the Gateway reach the
# pod from Cilium's Envoy, whose traffic has the reserved identity "ingress", so they were dropped. Admit it too.
set -euo pipefail
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: pricing-ingress, namespace: pricing}
spec:
  endpointSelector: {matchLabels: {app: pricing}}
  ingress:
    - fromEndpoints:
        - matchLabels: {k8s:io.kubernetes.pod.namespace: pricing}
      toPorts: [{ports: [{port: "80", protocol: TCP}]}]
    - fromEntities: [ingress]
      toPorts: [{ports: [{port: "80", protocol: TCP}]}]
Y
