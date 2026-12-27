#!/usr/bin/env bash
# Task 2: NodePort Service web-np on 30080 with externalTrafficPolicy Local: no source NAT, local pods only.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-np
spec:
  type: NodePort
  selector: {app: web}
  externalTrafficPolicy: Local
  ports:
    - {name: http, port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
YAML
