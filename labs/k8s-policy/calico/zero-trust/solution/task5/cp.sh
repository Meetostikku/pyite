#!/usr/bin/env bash
# Task 5: api may reach the order database outside the cluster, by its address (192.168.20.100, TCP 5432).
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: api-to-orders-db, namespace: shop}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 192.168.20.100/32}}]
      ports: [{protocol: TCP, port: 5432}]
Y
sleep 3
