#!/usr/bin/env bash
# Task 4: the payments team allows HTTPRoutes in namespace shop to use its Services.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - >/dev/null <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: ReferenceGrant
metadata: {name: shop-routes, namespace: payments}
spec:
  from: [{group: gateway.networking.k8s.io, kind: HTTPRoute, namespace: shop}]
  to: [{group: "", kind: Service}]
Y
