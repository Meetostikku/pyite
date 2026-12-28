#!/usr/bin/env bash
# Task 3: a dual-stack Service for pods a and b: one ClusterIP from each Service range, IPv6 first.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Service
metadata: {name: web}
spec:
  ipFamilyPolicy: RequireDualStack
  ipFamilies: [IPv6, IPv4]
  selector: {app: web}
  ports: [{port: 80, targetPort: 80}]
Y
# kube-proxy writes the Service into its nftables tables within seconds
for _ in $(seq 1 30); do [ "$(kubectl get endpointslices -l kubernetes.io/service-name=web --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 2; done
sleep 5
