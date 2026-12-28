#!/usr/bin/env bash
# Task 4: pyite-cni gives new pods MTU 9000 on both ends of their veth (the path to lab, eth1, is 9500), and
# a pod jumbo shows it. The chain after it stays as in Task 3.
set -euo pipefail
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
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
JSON
kubectl get pod jumbo >/dev/null 2>&1 || kubectl run jumbo --image=busybox:1.36.1 --restart=Never -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/jumbo --timeout=90s >/dev/null
