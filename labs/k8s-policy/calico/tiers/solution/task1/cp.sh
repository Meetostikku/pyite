#!/usr/bin/env bash
# Task 1: the shop team's "temporary" test policy - dev's pods may call api. It adds to the union of shop's allows.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: api-from-dev
  namespace: shop
  annotations: {note: "temporary, for the dev team's tests"}
spec:
  podSelector: {matchLabels: {app: api}}
  policyTypes: [Ingress]
  ingress:
    - from: [{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: dev}}}]
      ports: [{protocol: TCP, port: 8080}]
Y
sleep 3
