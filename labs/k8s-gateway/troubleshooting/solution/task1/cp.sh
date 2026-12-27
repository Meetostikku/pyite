#!/usr/bin/env bash
# Ticket 1: route blog named a listener that doesn't exist ("blogs"), so it never attached to the plain HTTP
# listener for blog.example. Point it at listener blog.
set -euo pipefail
# The lab sets up Cilium, the applications and the edge in the background after the nodes register: wait for it.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl -n blog patch httproute blog --type=merge -p '{"spec":{"parentRefs":[{"name":"shared","namespace":"infra","sectionName":"blog"},{"name":"shared","namespace":"infra","sectionName":"blog-https"}]}}' >/dev/null
