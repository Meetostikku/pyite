#!/usr/bin/env bash
# Task 1: ClusterIP Service web in front of the web pods.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
