#!/usr/bin/env bash
# Task 3: NodePort Service web-np on port 30080 of every node.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-np
spec:
  type: NodePort
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
YAML
