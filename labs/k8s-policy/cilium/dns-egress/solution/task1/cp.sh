#!/usr/bin/env bash
# Task 1: web may open repo.example on TCP 80, by name; the agent's DNS proxy learns its address.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: web-to-repo, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: web}}
  egress:
    - toFQDNs: [{matchName: repo.example}]
      toPorts: [{ports: [{port: "80", protocol: TCP}]}]
Y
sleep 5
