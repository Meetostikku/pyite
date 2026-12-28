#!/usr/bin/env bash
# Task 3: web may reach the shared host by the name repo.example only: an HTTP host rule in Envoy on top of toFQDNs.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: web-to-repo, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: web}}
  egress:
    - toFQDNs: [{matchName: repo.example}]
      toPorts:
        - ports: [{port: "80", protocol: TCP}]
          rules:
            http: [{method: GET, host: "repo.example"}]
Y
sleep 8
