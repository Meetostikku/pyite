#!/usr/bin/env bash
# Task 2: pod hostnet on w1 in the node's own network namespace.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: hostnet
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: shell
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/hostnet --timeout=90s >/dev/null
