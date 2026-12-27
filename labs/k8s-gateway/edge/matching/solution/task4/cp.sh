#!/usr/bin/env bash
# Task 4: listener grpc for grpc.example on port 80, and the grpc team's GRPCRoute - Echo to grpc-v1, EchoTwo to
# grpc-v2, and server reflection (which grpcurl asks first) to grpc-v1.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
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
    - name: vault-tls
      protocol: TLS
      port: 8443
      hostname: vault.example
      tls: {mode: Passthrough}
      allowedRoutes:
        kinds: [{kind: TLSRoute}]
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: vault}}
    - name: grpc
      protocol: HTTP
      port: 80
      hostname: grpc.example
      allowedRoutes:
        kinds: [{kind: GRPCRoute}]
        namespaces:
          from: Selector
          selector: {matchLabels: {kubernetes.io/metadata.name: grpc}}
---
apiVersion: gateway.networking.k8s.io/v1
kind: GRPCRoute
metadata: {name: echo, namespace: grpc}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: grpc}]
  hostnames: [grpc.example]
  rules:
    - matches: [{method: {service: gateway_api_conformance.echo_basic.grpcecho.GrpcEcho, method: Echo}}]
      backendRefs: [{name: grpc-v1, port: 50051}]
    - matches: [{method: {service: gateway_api_conformance.echo_basic.grpcecho.GrpcEcho, method: EchoTwo}}]
      backendRefs: [{name: grpc-v2, port: 50051}]
    - matches:
        - method: {service: grpc.reflection.v1.ServerReflection}
        - method: {service: grpc.reflection.v1alpha.ServerReflection}
      backendRefs: [{name: grpc-v1, port: 50051}]
Y
