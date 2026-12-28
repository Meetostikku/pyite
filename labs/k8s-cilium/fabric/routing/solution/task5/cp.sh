#!/usr/bin/env bash
# Task 5: web-lb, a LoadBalancer Service with an address from Cilium's LB IPAM pool, and an advertisement
# that announces it. leaf1.conf and leaf2.conf (applied after cp) let it in.
set -euo pipefail
kubectl apply -f /root/k8s/web-lb.yaml >/dev/null
for _ in $(seq 1 30); do
  [ "$(kubectl get svc web-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')" = 198.51.100.10 ] && break; sleep 2
done
