#!/usr/bin/env bash
# Task 3: a staged default deny for shop's ingress (evaluated, never enforced), then one request from web.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: StagedKubernetesNetworkPolicy
metadata: {name: default-deny-ingress, namespace: shop}
spec:
  podSelector: {}
  policyTypes: [Ingress]
Y
sleep 5
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items >/dev/null 2>&1 || true
