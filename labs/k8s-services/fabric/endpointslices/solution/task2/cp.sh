#!/usr/bin/env bash
# Task 2: scale web from three pods to six; the EndpointSlice grows to six endpoints.
set -euo pipefail
kubectl scale deployment web --replicas=6 >/dev/null
kubectl wait --for=condition=Available deployment/web --timeout=120s >/dev/null
