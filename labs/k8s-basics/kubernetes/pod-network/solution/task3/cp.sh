#!/usr/bin/env bash
# Task 3: cli fetches a page from client's server on port 8081, naming its own pod address in the request.
set -euo pipefail
IP=$(kubectl get pod cli -o jsonpath='{.status.podIP}')
# client's server may still be starting: try for up to 60 s.
for _ in $(seq 1 30); do
  kubectl exec cli -- wget -qO /dev/null -T2 "http://192.168.20.100:8081/?from=$IP" 2>/dev/null && break
  sleep 2
done
