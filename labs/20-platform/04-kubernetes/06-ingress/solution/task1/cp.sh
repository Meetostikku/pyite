#!/usr/bin/env bash
# Task 1: Traefik as the ingress controller (and Gateway API implementation), a second app api,
# and Ingress site routing by host name.
set -euo pipefail
# `labctl start --solved` runs this right after deploy (#475): wait up to 100 s for the three nodes to
# register and go Ready first.
for _ in $(seq 1 50); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=100s >/dev/null
kubectl apply -f /opt/pyite/gateway-api.yaml -f /opt/pyite/traefik.yaml >/dev/null
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: api
spec:
  replicas: 1
  selector:
    matchLabels: {app: api}
  template:
    metadata:
      labels: {app: api}
    spec:
      nodeSelector: {kubernetes.io/hostname: w2}
      containers:
        - name: api
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: api
spec:
  selector: {app: api}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: site
spec:
  ingressClassName: traefik
  rules:
    - host: shop.example
      http:
        paths:
          - {path: /, pathType: Prefix, backend: {service: {name: web, port: {number: 80}}}}
    - host: api.example
      http:
        paths:
          - {path: /, pathType: Prefix, backend: {service: {name: api, port: {number: 80}}}}
YAML
kubectl -n traefik rollout status deployment/traefik --timeout=120s >/dev/null
kubectl rollout status deployment/api --timeout=90s >/dev/null
