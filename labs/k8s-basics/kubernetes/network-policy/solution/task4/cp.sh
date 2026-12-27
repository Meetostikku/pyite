#!/usr/bin/env bash
# Task 4: let pods in namespace default (and only that namespace) reach books on TCP 80.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: books-from-default
  namespace: ledger
spec:
  podSelector:
    matchLabels: {app: books}
  policyTypes: [Ingress]
  ingress:
    - from:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: default}
      ports:
        - {protocol: TCP, port: 80}
YAML
for _ in $(seq 1 30); do kubectl exec cli -- wget -qO- -T2 http://books.ledger/ >/dev/null 2>&1 && break; sleep 2; done
