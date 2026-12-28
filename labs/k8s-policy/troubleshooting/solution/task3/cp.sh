#!/usr/bin/env bash
# Ticket 3: the security tier's metrics guard passed a namespace that doesn't exist (obs); pass ops to the shop's own policy.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: security.metrics-guard}
spec:
  tier: security
  order: 5
  selector: projectcalico.org/namespace == 'shop' && app == 'api'
  types: [Ingress]
  ingress:
    - action: Pass
      protocol: TCP
      source: {namespaceSelector: projectcalico.org/name == 'ops'}
      destination: {ports: [9090]}
    - action: Deny
      protocol: TCP
      destination: {ports: [9090]}
Y
sleep 5
