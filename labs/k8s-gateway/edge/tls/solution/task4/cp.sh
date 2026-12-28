#!/usr/bin/env bash
# Task 4: rotate shop.example's certificate: a new key and certificate with O=Shop in the same Secret; the Gateway is untouched.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
pyite-cert shop.example --org Shop >/dev/null
kubectl -n infra create secret tls shop-cert --cert=/root/certs/shop.example.crt --key=/root/certs/shop.example.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
