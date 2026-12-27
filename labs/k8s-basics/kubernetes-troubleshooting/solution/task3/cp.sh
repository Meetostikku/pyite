#!/usr/bin/env bash
# Ticket 3: the frontend's egress policy allowed only TCP 80 to the api pods, so its DNS lookups to
# CoreDNS were dropped. Add an egress rule for DNS to CoreDNS (UDP and TCP port 53).
set -euo pipefail
for _ in $(seq 1 150); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
kubectl apply -f - <<'YAML' >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: frontend-dns, namespace: pay}
spec:
  podSelector:
    matchLabels: {app: frontend}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: kube-system}
          podSelector:
            matchLabels: {k8s-app: kube-dns}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
YAML
