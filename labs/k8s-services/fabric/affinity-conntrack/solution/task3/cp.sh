#!/usr/bin/env bash
# Task 3: an echo pod on w1 and internalTrafficPolicy Local on echo, so w1's clients should stay on w1.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: echo-w1
  labels: {app: echo}
spec:
  nodeName: w1
  terminationGracePeriodSeconds: 0
  containers:
    - name: echo
      image: busybox:1.36.1
      command: ["sh", "-c", "while true; do nc -lu -p 9000 -e hostname; done"]
YAML
kubectl patch service echo -p '{"spec":{"internalTrafficPolicy":"Local"}}' >/dev/null
kubectl wait --for=condition=Ready pod/echo-w1 --timeout=90s >/dev/null
sleep 3
