#!/usr/bin/env bash
# Task 1: a default deny in shop and in pay - every pod selected, both directions, nothing allowed.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: default-deny, namespace: shop}
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: default-deny, namespace: pay}
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
Y
sleep 3
