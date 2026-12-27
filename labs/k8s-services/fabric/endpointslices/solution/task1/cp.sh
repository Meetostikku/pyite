#!/usr/bin/env bash
# Task 1: Deployment web (one pod per node, with a readiness probe), Service web, and a client pod on each worker.
set -euo pipefail
# `labctl start --solved` runs this right after deploy (#475): wait for the three nodes to be Ready first.
for _ in $(seq 1 50); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=100s >/dev/null
# safe twice: an existing web keeps its replica count (Task 2 scales it), so apply it only when it is missing
kubectl get deployment web >/dev/null 2>&1 || kubectl apply -f - >/dev/null <<'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
spec:
  replicas: 3
  selector:
    matchLabels: {app: web}
  template:
    metadata:
      labels: {app: web}
    spec:
      topologySpreadConstraints:
        - {maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: DoNotSchedule, labelSelector: {matchLabels: {app: web}}}
      terminationGracePeriodSeconds: 900
      containers:
        - name: web
          image: busybox:1.36.1
          env:
            - name: NODE
              valueFrom: {fieldRef: {fieldPath: spec.nodeName}}
          command:
            - sh
            - -c
            - |
              mkdir -p /www/cgi-bin
              echo "$(hostname) on $NODE" > /www/index.html
              printf '#!/bin/sh\nprintf "Content-Type: text/plain\\n\\n%%s from %%s\\n" "$(cat /www/index.html)" "$REMOTE_ADDR"\n' > /www/cgi-bin/who
              chmod +x /www/cgi-bin/who
              touch /www/ready
              exec httpd -f -p 0.0.0.0:80 -h /www
          readinessProbe:
            httpGet: {path: /ready, port: 80}
            periodSeconds: 2
          lifecycle:
            preStop:
              exec: {command: ["sleep", "840"]}
YAML
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Service
metadata:
  name: web
spec:
  selector: {app: web}
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: cli-w1
spec:
  nodeName: w1
  terminationGracePeriodSeconds: 0
  containers:
    - {name: cli, image: busybox:1.36.1, command: ["sleep", "infinity"]}
---
apiVersion: v1
kind: Pod
metadata:
  name: cli-w2
spec:
  nodeName: w2
  terminationGracePeriodSeconds: 0
  containers:
    - {name: cli, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Available deployment/web --timeout=120s >/dev/null
kubectl wait --for=condition=Ready pod/cli-w1 pod/cli-w2 --timeout=90s >/dev/null
