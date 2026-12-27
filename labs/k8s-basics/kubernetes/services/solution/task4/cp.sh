#!/usr/bin/env bash
# Task 4: Service orders, made before any pod has its label (an empty EndpointSlice and kube-proxy's REJECT
# rule), then Deployment orders with a readiness probe, so the slice fills with two ready endpoints.
set -euo pipefail
# kubectl create service clusterip sets the selector app=orders and one port named 80-80.
kubectl get svc orders >/dev/null 2>&1 || kubectl create service clusterip orders --tcp=80:80 >/dev/null
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: orders
spec:
  replicas: 2
  selector:
    matchLabels: {app: orders}
  template:
    metadata:
      labels: {app: orders}
    spec:
      containers:
        - name: orders
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && touch /www/ready && exec httpd -f -p 80 -h /www"]
          readinessProbe:
            httpGet: {path: /ready, port: 80}
            periodSeconds: 2
            failureThreshold: 1
YAML
kubectl rollout status deployment/orders --timeout=120s >/dev/null
# Both pods ready again (the workbook takes one out and puts it back): recreate /www/ready where it is missing.
for p in $(kubectl get pods -l app=orders -o name); do kubectl exec "$p" -- touch /www/ready; done
for _ in $(seq 1 30); do
  [ "$(kubectl get endpointslices -l kubernetes.io/service-name=orders -o jsonpath='{range .items[*].endpoints[*]}{.conditions.ready}{"\n"}{end}' | grep -c '^true$')" = 2 ] && break
  sleep 2
done
