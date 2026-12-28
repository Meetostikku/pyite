#!/usr/bin/env bash
# Task 5: a /reports rule to web with timeouts: 2 s for each backend request, 4 s for the whole request.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - >/dev/null <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop-https}]
  hostnames: [shop.example]
  rules:
    - matches: [{path: {type: PathPrefix, value: /}}]
      backendRefs: [{name: web, port: 80, weight: 90}, {name: web-canary, port: 80, weight: 10}]
    - matches: [{path: {type: PathPrefix, value: /}, headers: [{name: x-canary, value: "yes"}]}]
      backendRefs: [{name: web-canary, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /api}}]
      filters: [{type: RequestMirror, requestMirror: {backendRef: {name: web-shadow, port: 80}}}]
      backendRefs: [{name: api, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /api}, method: GET, queryParams: [{name: version, value: "2"}]}]
      backendRefs: [{name: api-v2, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /pay}}]
      backendRefs: [{name: checkout, namespace: payments, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /reports}}]
      backendRefs: [{name: web, port: 80}]
      timeouts: {request: 4s, backendRequest: 2s}
Y
