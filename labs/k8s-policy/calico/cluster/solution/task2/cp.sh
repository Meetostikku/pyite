#!/usr/bin/env bash
# Task 2: the platform's guarantee - dev never reaches pay, whatever pay's policies say (Admin tier, Deny).
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: admin-deny-dev-to-pay}
spec:
  tier: Admin
  priority: 10
  subject:
    namespaces: {matchLabels: {kubernetes.io/metadata.name: pay}}
  ingress:
    - name: no-dev
      action: Deny
      from: [{namespaces: {matchLabels: {kubernetes.io/metadata.name: dev}}}]
Y
sleep 5
