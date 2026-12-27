#!/usr/bin/env bash
# Task 4: start a throwaway pod, then delete it: the plugin's DEL removes its veth and frees its address.
# (A scratch left from an earlier run is deleted first, so the script can run twice.)
set -euo pipefail
kubectl delete pod scratch --ignore-not-found --wait=true --timeout=60s >/dev/null
kubectl run scratch --image=busybox:1.36.1 --restart=Never -- sleep 3600 >/dev/null
kubectl wait --for=condition=Ready pod/scratch --timeout=90s >/dev/null
kubectl delete pod scratch --wait=true --timeout=60s >/dev/null
