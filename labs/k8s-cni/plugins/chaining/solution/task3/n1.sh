#!/usr/bin/env bash
# Task 3: add bandwidth to the chain, and a pod slow limited to 1 Mbit/s towards it (ingress-bandwidth).
set -euo pipefail
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
    {"type": "portmap", "capabilities": {"portMappings": true}},
    {"type": "bandwidth", "capabilities": {"bandwidth": true}}
  ]
}
JSON
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: slow
  annotations: {kubernetes.io/ingress-bandwidth: 1M}
spec:
  containers:
    - {name: slow, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/slow --timeout=90s >/dev/null
