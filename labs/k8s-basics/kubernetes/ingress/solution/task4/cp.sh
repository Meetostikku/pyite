#!/usr/bin/env bash
# Task 4: IngressClass traefik becomes the cluster's default, app files answers on a few paths, and Ingress paths
# (created without ingressClassName, so the API server fills in the default) matches /api Exact and /shop Prefix.
set -euo pipefail
kubectl annotate ingressclass traefik ingressclass.kubernetes.io/is-default-class=true --overwrite >/dev/null
kubectl apply -f - <<'YAML' >/dev/null
apiVersion: apps/v1
kind: Deployment
metadata:
  name: files
spec:
  replicas: 1
  selector:
    matchLabels: {app: files}
  template:
    metadata:
      labels: {app: files}
    spec:
      containers:
        - name: files
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www/shop && echo 'files /api' >/www/api && echo 'files /shop/cart' >/www/shop/cart && echo 'files /shopping' >/www/shopping && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: files
spec:
  selector: {app: files}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: paths
spec:
  rules:
    - host: paths.example
      http:
        paths:
          - {path: /api, pathType: Exact, backend: {service: {name: files, port: {number: 80}}}}
          - {path: /shop, pathType: Prefix, backend: {service: {name: files, port: {number: 80}}}}
YAML
kubectl rollout status deployment/files --timeout=90s >/dev/null
