#!/usr/bin/env bash
# Ticket 3: Secret blog-cert held shop.example's certificate. Issue one for blog.example and replace it.
set -euo pipefail
# The lab sets up Cilium, the applications and the edge in the background after the nodes register: wait for it.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
[ -f /root/certs/blog.example.crt ] || pyite-cert blog.example
kubectl -n infra create secret tls blog-cert --cert=/root/certs/blog.example.crt --key=/root/certs/blog.example.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
