#!/usr/bin/env bash
# Task 1: Service web-local with internalTrafficPolicy Local: a client pod reaches only the web pods on its own node.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-local
spec:
  selector: {app: web}
  internalTrafficPolicy: Local
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
