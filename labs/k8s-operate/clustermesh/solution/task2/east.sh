#!/usr/bin/env bash
# Task 2: east lists west (its apiserver on 192.168.2.20:32379); the shared CA means no certificates in the list.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
cat >/root/mesh.yaml <<'Y'
clustermesh:
  config:
    enabled: true
    clusters:
      - name: west
        ips: ["192.168.2.20"]
        port: 32379
Y
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system --reuse-values -f /root/mesh.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=300s
kubectl -n kube-system rollout status deploy/clustermesh-apiserver --timeout=300s
# until this agent lists the other cluster's node
for _ in $(seq 1 60); do kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg node list 2>/dev/null | grep -q '^west/' && break; sleep 3; done
