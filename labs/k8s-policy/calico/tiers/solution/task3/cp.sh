#!/usr/bin/env bash
# Task 3: the tier passes by default, so the policy needs no Pass rule of its own.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: Tier
metadata: {name: security}
spec: {order: 300, defaultAction: Pass}
---
apiVersion: projectcalico.org/v3
kind: GlobalNetworkPolicy
metadata: {name: security.dev-to-shop}
spec:
  tier: security
  order: 10
  selector: projectcalico.org/namespace == 'shop'
  types: [Ingress]
  ingress:
    - action: Log
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
    - action: Deny
      source: {namespaceSelector: projectcalico.org/name == 'dev'}
Y
sleep 5
