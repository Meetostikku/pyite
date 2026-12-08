#!/usr/bin/env bash
# Task 1: Deployment web with one pod on w1 and one on w2, and a client pod cli on cp.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 2
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions: [{key: kubernetes.io/hostname, operator: In, values: [w1, w2]}]
        podAntiAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            - labelSelector: {matchLabels: {app: web}}
              topologyKey: kubernetes.io/hostname
      containers:
        - name: web
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Pod
metadata:
  name: cli
spec:
  nodeName: cp
  containers:
    - name: cli
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl rollout status deployment/web --timeout=90s >/dev/null
kubectl wait --for=condition=Ready pod/cli --timeout=90s >/dev/null
