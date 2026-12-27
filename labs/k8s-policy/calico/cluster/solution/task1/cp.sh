#!/usr/bin/env bash
# Task 1: pay's team opens ledger to ops and dev (their own NetworkPolicy, next to ledger-from-api).
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: ledger-from-teams, namespace: pay}
spec:
  podSelector: {matchLabels: {app: ledger}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: dev}}
      ports: [{protocol: TCP, port: 8080}]
Y
sleep 3
