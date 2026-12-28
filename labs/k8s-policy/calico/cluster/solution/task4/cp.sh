#!/usr/bin/env bash
# Task 4: every app namespace is closed by default (Baseline tier): what no team allows is denied.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: policy.networking.k8s.io/v1alpha2
kind: ClusterNetworkPolicy
metadata: {name: baseline-apps-closed}
spec:
  tier: Baseline
  priority: 10
  subject:
    namespaces: {matchLabels: {zone: apps}}
  ingress:
    - name: closed-unless-allowed
      action: Deny
      from: [{namespaces: {}}]
Y
sleep 5
