#!/usr/bin/env bash
# Ticket 2: Service shop selected app=shop, but the shop pods are labeled app=shop-web, so its
# EndpointSlice stayed empty. Point the selector at the pods' real label.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for cp.sh to apply the tickets first.
for _ in $(seq 1 150); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
kubectl -n shop patch service shop --type merge -p '{"spec":{"selector":{"app":"shop-web"}}}' >/dev/null
