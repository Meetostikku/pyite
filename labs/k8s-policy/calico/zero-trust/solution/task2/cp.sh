#!/usr/bin/env bash
# Task 2: shop's and pay's pods may ask CoreDNS (and only CoreDNS) for names, on UDP and TCP 53.
set -euo pipefail
for n in shop pay; do
kubectl apply -f - >/dev/null <<Y
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-dns, namespace: $n}
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}
          podSelector: {matchLabels: {k8s-app: kube-dns}}
      ports: [{protocol: UDP, port: 53}, {protocol: TCP, port: 53}]
Y
done
sleep 3
