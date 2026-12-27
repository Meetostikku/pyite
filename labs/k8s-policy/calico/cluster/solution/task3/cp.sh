#!/usr/bin/env bash
# Task 3: pay is closed at the Admin tier, except shop and ops, whose access pay's own team decides (Pass).
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: admin-pay-lockdown}
spec:
  tier: Admin
  priority: 20
  subject:
    namespaces: {matchLabels: {kubernetes.io/metadata.name: pay}}
  ingress:
    - name: teams-decide
      action: Pass
      from:
        - namespaces:
            matchExpressions: [{key: kubernetes.io/metadata.name, operator: In, values: [shop, ops]}]
    - name: nobody-else
      action: Deny
      from: [{namespaces: {}}]
Y
sleep 5
