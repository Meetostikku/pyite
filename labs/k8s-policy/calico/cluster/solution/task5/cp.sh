#!/usr/bin/env bash
# Task 5: dev's team opens its test server to ops/monitor with its own NetworkPolicy, which runs before Baseline.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: probe-from-monitor, namespace: dev}
spec:
  podSelector: {matchLabels: {app: probe}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: ops}}
          podSelector: {matchLabels: {app: monitor}}
      ports: [{protocol: TCP, port: 8080}]
Y
sleep 3
