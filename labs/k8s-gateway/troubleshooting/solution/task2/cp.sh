#!/usr/bin/env bash
# Ticket 2: the ReferenceGrant for route shop's /pay backend was created in namespace shop; a grant only covers
# objects in its own namespace, so it must be in payments, where Service checkout is.
set -euo pipefail
# The lab sets up Cilium, the applications and the edge in the background after the nodes register: wait for it.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl -n shop delete referencegrant shop-routes --ignore-not-found >/dev/null
kubectl apply -f - >/dev/null <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: ReferenceGrant
metadata: {name: shop-routes, namespace: payments}
spec:
  from: [{group: gateway.networking.k8s.io, kind: HTTPRoute, namespace: shop}]
  to: [{group: "", kind: Service}]
Y
