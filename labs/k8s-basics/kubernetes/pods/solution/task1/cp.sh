#!/usr/bin/env bash
# Task 1: pod duo on w1, two containers in one network namespace.
set -euo pipefail
# `labctl start --solved` runs this right after deploy (#475): wait up to 300 s for the three nodes to
# register, then up to 300 s for them to go Ready (a loaded host needs more than 100 s, #1991).
for _ in $(seq 1 150); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=300s >/dev/null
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
