#!/usr/bin/env bash
# Task 2: headless Service web-headless: DNS answers with the pod addresses, no ClusterIP.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-headless
spec:
  clusterIP: None
  selector: {app: web}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
YAML
