#!/usr/bin/env bash
# Task 2: a NetworkAttachmentDefinition storage (macvlan on n1's eth2, addresses from host-local), and a pod
# db that asks for it: eth0 on the cluster network, net1 on the storage LAN.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage}
spec:
  config: |
    {
      "cniVersion": "1.1.0",
      "name": "storage",
      "type": "macvlan",
      "master": "eth2",
      "mode": "bridge",
      "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.30.0/24", "rangeStart": "192.168.30.100", "rangeEnd": "192.168.30.119"}]]}
    }
---
apiVersion: v1
kind: Pod
metadata:
  name: db
  annotations: {k8s.v1.cni.cncf.io/networks: storage}
spec:
  containers:
    - {name: db, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/db --timeout=90s >/dev/null
