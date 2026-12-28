#!/usr/bin/env bash
# Task 2: the Service web, ClusterIP port 80, in front of two web pods (one per node) on port 8080.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Pod
metadata: {name: web-cp, labels: {app: web}}
spec:
  nodeName: cp
  containers:
  - {name: httpd, image: "busybox:1.36.1", command: [httpd, -f, -p, "8080", -h, /etc]}
---
apiVersion: v1
kind: Pod
metadata: {name: web-w1, labels: {app: web}}
spec:
  nodeName: w1
  containers:
  - {name: httpd, image: "busybox:1.36.1", command: [httpd, -f, -p, "8080", -h, /etc]}
---
apiVersion: v1
kind: Service
metadata: {name: web}
spec:
  selector: {app: web}
  ports:
  - {port: 80, targetPort: 8080}
Y
kubectl wait --for=condition=Ready pod/web-cp pod/web-w1 --timeout=300s >/dev/null
