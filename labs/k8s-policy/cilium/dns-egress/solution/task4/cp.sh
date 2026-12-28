#!/usr/bin/env bash
# Task 4: shop/monitor may reach the API server, as Cilium's kube-apiserver entity, on TCP 6443.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: monitor-to-apiserver, namespace: shop}
spec:
  endpointSelector: {matchLabels: {app: monitor}}
  egress:
    - toEntities: [kube-apiserver]
      toPorts: [{ports: [{port: "6443", protocol: TCP}]}]
Y
sleep 5
