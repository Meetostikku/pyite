#!/usr/bin/env bash
# Task 1: put Multus (thin plugin) in front of the pyite network. containerd uses the first file in
# /etc/cni/net.d by name, so 00-multus.conf wins; Multus calls pyite for every pod's eth0, then any extra
# networks the pod's annotation asks for. It reads those from the API with n1's kubeconfig. The delegate is
# chaining's final list; capabilities let containerd pass hostPorts and bandwidth limits through Multus.
set -euo pipefail
kubectl apply -f /opt/pyite/multus-crd.yaml >/dev/null
cat >/etc/cni/net.d/00-multus.conf <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "multus-cni-network",
  "type": "multus",
  "kubeconfig": "/etc/rancher/k3s/k3s.yaml",
  "cniDir": "/var/lib/cni/multus",
  "binDir": "/opt/cni/bin",
  "capabilities": {"portMappings": true, "bandwidth": true},
  "delegates": [
    {
      "cniVersion": "1.1.0",
      "name": "pyite",
      "plugins": [
        {"type": "pyite-cni", "subnet": "10.42.0.0/24", "mtu": 9000},
        {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
        {"type": "portmap", "capabilities": {"portMappings": true}},
        {"type": "bandwidth", "capabilities": {"bandwidth": true}}
      ]
    }
  ]
}
JSON
for _ in $(seq 1 30); do kubectl get crd network-attachment-definitions.k8s.cni.cncf.io >/dev/null 2>&1 && break; sleep 1; done
kubectl get pod plain >/dev/null 2>&1 || kubectl run plain --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/plain --timeout=90s >/dev/null
