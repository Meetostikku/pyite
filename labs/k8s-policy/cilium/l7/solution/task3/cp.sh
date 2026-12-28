#!/usr/bin/env bash
# Task 3: the health check on cp may read /healthz too (a second HTTP rule, from the host).
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: api-health, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: api}}
  ingress:
    - fromEntities: [host, remote-node]
      toPorts:
        - ports: [{port: "8080", protocol: TCP}]
          rules:
            http: [{method: GET, path: "/healthz"}]
Y
sleep 8
