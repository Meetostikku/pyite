#!/usr/bin/env bash
# Ticket 2: the site file turned kube-proxy replacement off, on a cluster with no kube-proxy: nothing answers
# NodePorts. Take the line out (the base values turn it on) and apply with Helm.
set -euo pipefail
for _ in $(seq 1 300); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
sed -i '/^kubeProxyReplacement:/d' /root/cluster.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/native.yaml -f /root/cluster.yaml   # the command in /root/cluster.yaml's header >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
