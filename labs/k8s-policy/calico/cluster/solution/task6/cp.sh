#!/usr/bin/env bash
# Task 6: ops runs node-stats, a hostNetwork pod on w1 serving TCP 9100 on the node's own address.
set -euo pipefail
kubectl apply -f - >/dev/null <<'Y'
apiVersion: v1
kind: Pod
metadata: {name: node-stats, namespace: ops, labels: {app: node-stats}}
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: c
      image: busybox:1.36.1
      command: [sh, -c, "mkdir -p /s && echo node-stats >/s/index.html && exec httpd -f -p 9100 -h /s"]
Y
kubectl wait --for=condition=Ready pod/node-stats -n ops --timeout=120s >/dev/null
