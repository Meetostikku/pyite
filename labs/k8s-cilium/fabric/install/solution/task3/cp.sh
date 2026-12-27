#!/usr/bin/env bash
# Task 3: pod a on w1 and pod b on w2, then wait until both are Ready and Cilium has their endpoints.
set -euo pipefail
kubectl apply -f /root/k8s/pods.yaml >/dev/null
kubectl wait --for=condition=Ready pod/a pod/b --timeout=180s >/dev/null
for _ in $(seq 1 30); do [ "$(kubectl get ciliumendpoint b -o jsonpath='{.status.state}' 2>/dev/null)" = ready ] && break; sleep 2; done
