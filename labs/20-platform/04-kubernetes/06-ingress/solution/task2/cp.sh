#!/usr/bin/env bash
# Task 2: the same idea with the Gateway API: a GatewayClass, a Gateway, and an HTTPRoute that
# splits new.example evenly between web and api.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: gateway.networking.k8s.io/v1
kind: GatewayClass
metadata:
  name: traefik
spec:
  controllerName: traefik.io/gateway-controller
---
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gw
spec:
  gatewayClassName: traefik
  listeners:
    - {name: http, protocol: HTTP, port: 80}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: canary
spec:
  parentRefs:
    - {name: gw}
  hostnames: [new.example]
  rules:
    - backendRefs:
        - {name: web, port: 80, weight: 50}
        - {name: api, port: 80, weight: 50}
YAML
