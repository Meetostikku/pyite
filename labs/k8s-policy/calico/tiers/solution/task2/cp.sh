#!/usr/bin/env bash
# Task 2: security's own tier, before the default tier, with one policy: log and deny dev into shop, pass the rest on.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: Tier
metadata: {name: security}
spec: {order: 300}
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
    - action: Pass
Y
sleep 5
