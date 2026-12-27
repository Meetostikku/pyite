#!/usr/bin/env bash
# Task 5 only reads state (the CiliumNode, the health probes): wait until w1's agent reaches all three nodes.
set -euo pipefail
p=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
for _ in $(seq 1 60); do
  kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg status 2>/dev/null | grep -qE '^Cluster health:\s+3/3' && break; sleep 3
done
