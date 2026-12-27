#!/usr/bin/env bash
# Task 6: shop/monitor may reach the API server, by the address and port kube-proxy rewrites the kubernetes Service to.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: monitor-to-apiserver, namespace: shop}
spec:
  podSelector: {matchLabels: {app: monitor}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 192.168.1.10/32}}]
      ports: [{protocol: TCP, port: 6443}]
Y
sleep 3
