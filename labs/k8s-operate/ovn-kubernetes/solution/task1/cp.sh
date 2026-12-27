#!/usr/bin/env bash
# Task 1: one pod on each node, a on cp and b on w1.
set -euo pipefail
for _ in $(seq 1 300); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
for p in a:cp b:w1; do
  kubectl run "${p%:*}" --image=busybox:1.36.1 --restart=Never --overrides="{\"spec\":{\"nodeName\":\"${p#*:}\"}}" -- sleep 86400 >/dev/null 2>&1 || true
done
kubectl wait --for=condition=Ready pod/a pod/b --timeout=300s >/dev/null
