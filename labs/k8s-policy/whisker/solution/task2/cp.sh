#!/usr/bin/env bash
# Task 2: the security team's tier, ahead of every team's policy, with one Deny from dev into shop; then one request
# from each pod, so Goldmane has a denied and an allowed flow.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: Tier
metadata: {name: security}
spec: {order: 300, defaultAction: Pass}
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: security.dev-to-shop}
spec:
  tier: security
  order: 10
  selector: projectcalico.org/namespace == 'shop'
  types: [Ingress]
  ingress:
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
Y
sleep 5
kubectl exec -n dev probe -- wget -qO- -T2 http://api.shop:8080/api/items >/dev/null 2>&1 || true
kubectl exec -n shop web -- wget -qO- -T2 http://api.shop:8080/api/items >/dev/null 2>&1 || true
