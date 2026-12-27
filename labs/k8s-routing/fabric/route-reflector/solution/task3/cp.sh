#!/usr/bin/env bash
# Task 3: switch the full node-to-node mesh off: each node keeps only its session with cp.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: BGPConfiguration
metadata:
  name: default
spec:
  nodeToNodeMeshEnabled: false
  asNumber: 64512
Y
sleep 10
