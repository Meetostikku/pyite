#!/usr/bin/env bash
# Task 1: the log plugin in the main server block, through a *.override key of coredns-custom; restart CoreDNS so
# it reads it now.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl -n kube-system patch configmap coredns-custom --type merge -p '{"data":{"log.override":"log\n"}}'
kubectl -n kube-system rollout restart deploy/coredns
kubectl -n kube-system rollout status deploy/coredns --timeout=120s
