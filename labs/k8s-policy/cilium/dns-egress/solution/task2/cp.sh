#!/usr/bin/env bash
# Task 2: shop's pods may look up names in the zone example and the cluster's own names only.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: cilium.io/v2
kind: CiliumNetworkPolicy
metadata: {name: allow-dns, namespace: shop}
spec:
  endpointSelector: {}
  egress:
    - toEndpoints:
        - matchLabels: {k8s:io.kubernetes.pod.namespace: kube-system, k8s-app: kube-dns}
      toPorts:
        - ports: [{port: "53", protocol: ANY}]
          rules:
            dns:
              - matchPattern: "*.example"
              - matchPattern: "**.cluster.local"
Y
sleep 5
