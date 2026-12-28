#!/usr/bin/env bash
# Task 2: a pod in each rack, a on w1 and b on w2, to follow a pod packet across the fabric.
set -euo pipefail
for p in a:w1 b:w2; do
  kubectl run ${p%:*} --image=busybox:1.36.1 --overrides="{\"spec\":{\"nodeName\":\"${p#*:}\"}}" -- sleep infinity >/dev/null
done
kubectl wait --for=condition=Ready pod/a pod/b --timeout=120s >/dev/null
