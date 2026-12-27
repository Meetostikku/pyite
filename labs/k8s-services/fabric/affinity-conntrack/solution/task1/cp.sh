#!/usr/bin/env bash
# Task 1: Service web-sticky with sessionAffinity ClientIP: each client address keeps its web pod.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-sticky
spec:
  selector: {app: web}
  sessionAffinity: ClientIP
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
