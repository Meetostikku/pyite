#!/usr/bin/env bash
# Task 1: pod duo on w1, two containers in one network namespace.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: duo
spec:
  nodeName: w1
  containers:
    - name: web
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
    - name: sidecar
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/duo --timeout=90s >/dev/null
