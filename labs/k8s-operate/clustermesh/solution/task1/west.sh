#!/usr/bin/env bash
# Task 1: the clustermesh-apiserver in this cluster, on its NodePort (32379); every install value kept.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system --reuse-values \
  --set clustermesh.useAPIServer=true --set clustermesh.config.enabled=true --set clustermesh.apiserver.service.type=NodePort
kubectl -n kube-system rollout status deploy/clustermesh-apiserver --timeout=600s
