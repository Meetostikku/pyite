#!/usr/bin/env bash
# Task 3: a second pod, client, reaches hello by its pod address and through Service hello.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: client}
spec:
  containers:
    - {name: client, image: busybox:1.36.1, command: ["sleep", "infinity"]}
---
apiVersion: v1
kind: Service
metadata: {name: hello}
spec:
  selector: {app: hello}
  ports: [{port: 80, targetPort: 80}]
YAML
kubectl wait --for=condition=Ready pod/client --timeout=90s >/dev/null
