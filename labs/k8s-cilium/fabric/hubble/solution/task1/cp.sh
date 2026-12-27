#!/usr/bin/env bash
# Task 1: the planted traffic: pod scanner in namespace lab and the policy that lets web take port 80 only.
set -euo pipefail
kubectl apply -f /root/k8s/scanner.yaml >/dev/null
kubectl -n lab wait --for=condition=Ready pod/scanner --timeout=180s >/dev/null
sleep 20   # a few rounds of scanner's requests, five seconds apart
