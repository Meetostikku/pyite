#!/usr/bin/env bash
# Task 3: Service web-near with trafficDistribution PreferSameZone: clients prefer web pods in their own rack.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web-near
spec:
  selector: {app: web}
  trafficDistribution: PreferSameZone
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
YAML
for _ in $(seq 1 30); do
  kubectl get endpointslice -l kubernetes.io/service-name=web-near -o jsonpath='{.items[*].endpoints[*].hints}' | grep -q rack2 && break; sleep 1
done
