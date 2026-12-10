#!/usr/bin/env bash
# Task 1: database pod db behind Service db, frontend pod fe, and a policy that lets only
# frontend pods reach db on TCP port 80.
set -euo pipefail
# `labctl start --solved` runs this right after deploy (#475): wait up to 100 s for the three nodes to
# register and go Ready first.
for _ in $(seq 1 50); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=100s >/dev/null
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: db
  labels: {app: db}
spec:
  nodeName: w2
  containers:
    - name: db
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo db > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: db
spec:
  selector: {app: db}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: fe
  labels: {role: frontend}
spec:
  nodeName: w1
  containers:
    - name: fe
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: db-allow-frontend
spec:
  podSelector:
    matchLabels: {app: db}
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector:
            matchLabels: {role: frontend}
      ports:
        - {protocol: TCP, port: 80}
YAML
kubectl wait --for=condition=Ready pod/db pod/fe --timeout=90s >/dev/null
