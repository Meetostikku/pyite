#!/usr/bin/env bash
# Task 1: a certificate for shop.example from the lab's certificate authority, in Secret infra/shop-cert, an HTTPS
# listener on port 443 that ends TLS with it, and route shop moved to that listener.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
[ -f /root/certs/shop.example.crt ] || pyite-cert shop.example
kubectl -n infra create secret tls shop-cert --cert=/root/certs/shop.example.crt --key=/root/certs/shop.example.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl apply -f - >/dev/null <<'Y'
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata: {name: shared, namespace: infra}
spec:
  gatewayClassName: cilium
  addresses: [{type: IPAddress, value: 198.51.100.20}]
  infrastructure:
    labels: {pyite.io/edge: gateway}
  listeners:
    - {name: http, protocol: HTTP, port: 80}
    - name: shop
      protocol: HTTP
      port: 80
      hostname: shop.example
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: shop}}
    - name: blog
      protocol: HTTP
      port: 80
      hostname: blog.example
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: blog}}
    - name: shop-https
      protocol: HTTPS
      port: 443
      hostname: shop.example
      tls:
        mode: Terminate
        certificateRefs: [{kind: Secret, name: shop-cert}]
      allowedRoutes:
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: shop}}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: shop, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop-https}]
  hostnames: [shop.example]
  rules:
    - backendRefs: [{name: web, port: 80}]
    - matches: [{path: {type: PathPrefix, value: /pay}}]
      backendRefs: [{name: checkout, namespace: payments, port: 80}]
Y
