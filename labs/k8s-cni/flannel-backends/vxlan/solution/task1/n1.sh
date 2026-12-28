#!/usr/bin/env bash
# Task 1: one BusyBox pod per node (DaemonSet hop), then wait until every node runs it.
set -euo pipefail
for _ in $(seq 1 150); do [ "$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready ')" -ge 3 ] && break; sleep 2; done
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: apps/v1
kind: DaemonSet
metadata: {name: hop}
spec:
  selector: {matchLabels: {app: hop}}
  template:
    metadata: {labels: {app: hop}}
    spec:
      terminationGracePeriodSeconds: 1
      containers:
        - name: hop
          image: busybox:1.36.1
          command: ["sleep", "infinity"]
YAML
kubectl rollout status ds/hop --timeout=180s >/dev/null
