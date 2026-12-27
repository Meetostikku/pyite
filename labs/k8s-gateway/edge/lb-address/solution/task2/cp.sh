#!/usr/bin/env bash
# Task 2: a LoadBalancer IP pool for Gateways only: Services in namespace infra (only the cluster operators create
# Services there) that carry the label the Gateway puts on its Service.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata: {name: gateways}
spec:
  blocks: [{start: 198.51.100.16, stop: 198.51.100.31}]
  serviceSelector:
    matchLabels: {io.kubernetes.service.namespace: infra, pyite.io/edge: gateway}
Y
