#!/usr/bin/env bash
# Task 5: a headless Service web-headless (clusterIP None) over the same web pods: DNS answers with the ready pods' addresses.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-headless
spec:
  clusterIP: None
  selector: {app: web}
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
for _ in $(seq 1 30); do
  kubectl get endpointslice -l kubernetes.io/service-name=web-headless -o name | grep -q . && break; sleep 1
done
sleep 3
