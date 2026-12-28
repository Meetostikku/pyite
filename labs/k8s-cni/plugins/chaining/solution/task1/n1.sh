#!/usr/bin/env bash
# Task 1: chain the tuning plugin after pyite-cni: every new pod gets net.core.somaxconn 512 in its namespace.
set -euo pipefail
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}}
  ]
}
JSON
kubectl get pod tuned >/dev/null 2>&1 || kubectl run tuned --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/tuned --timeout=90s >/dev/null
