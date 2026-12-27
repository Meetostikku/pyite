#!/usr/bin/env bash
# Task 4: the dhcp IPAM daemon on n1, NetworkAttachmentDefinition storage-dhcp (macvlan, ipam dhcp) and pod cache.
set -euo pipefail
# The daemon runs as a process named "dhcp" (/proc/<pid>/comm); start it only if none is running.
if ! grep -lx dhcp /proc/[0-9]*/comm 2>/dev/null | grep -q .; then
  rm -f /run/cni/dhcp.sock
  setsid nohup /opt/cni/bin/dhcp daemon >/var/log/cni-dhcp.log 2>&1 </dev/null &
  for _ in $(seq 1 20); do [ -S /run/cni/dhcp.sock ] && break; sleep 0.5; done
fi
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage-dhcp}
spec:
  config: |
    {"cniVersion": "1.1.0", "name": "storage-dhcp", "type": "macvlan", "master": "eth2", "mode": "bridge",
     "ipam": {"type": "dhcp"}}
---
apiVersion: v1
kind: Pod
metadata:
  name: cache
  annotations: {k8s.v1.cni.cncf.io/networks: storage-dhcp}
spec:
  containers:
    - {name: cache, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/cache --timeout=120s >/dev/null
