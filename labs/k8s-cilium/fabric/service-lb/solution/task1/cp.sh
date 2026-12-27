#!/usr/bin/env bash
# Task 1: the web Deployment (both pods on w2) and its Services web (ClusterIP) and web-np (NodePort 30080).
set -euo pipefail
kubectl apply -f /root/k8s/web.yaml >/dev/null
kubectl rollout status deploy/web --timeout=180s >/dev/null
sleep 5   # the agents' Service maps follow the EndpointSlice within a few seconds
