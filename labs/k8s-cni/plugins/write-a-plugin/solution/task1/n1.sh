#!/usr/bin/env bash
# Task 1: before any CNI configuration exists, a host-network pod that tolerates every taint runs on the
# NotReady node: containerd runs no plugin for it, and the kubelet starts it although the network isn't ready.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: agent}
spec:
  hostNetwork: true
  tolerations: [{operator: Exists}]
  containers:
    - {name: agent, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/agent --timeout=90s >/dev/null
