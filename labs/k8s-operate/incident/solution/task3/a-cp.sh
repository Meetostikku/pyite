#!/usr/bin/env bash
# Task 3: cluster A's DNS answered pricing.example with an address no one announces (198.51.100.21). Point it at
# cluster B's Gateway, 198.51.100.20, and restart CoreDNS so it reads the change now.
set -euo pipefail
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - <<'Y'
apiVersion: v1
kind: ConfigMap
metadata: {name: coredns-custom, namespace: kube-system}
data:
  example.server: |
    pricing.example:53 {
      hosts {
        198.51.100.20 pricing.example
      }
    }
Y
kubectl -n kube-system rollout restart deploy/coredns
kubectl -n kube-system rollout status deploy/coredns --timeout=120s
