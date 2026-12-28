#!/usr/bin/env bash
# Task 3: n1 routes the client network via lab; NetworkAttachmentDefinition storage-sbr (macvlan with a gateway,
# then sbr) and pod db2 on it.
set -euo pipefail
ip route replace 192.168.40.0/24 via 192.168.10.20
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: storage-sbr}
spec:
  config: |
    {
      "cniVersion": "1.1.0",
      "name": "storage-sbr",
      "plugins": [
        {"type": "macvlan", "master": "eth2", "mode": "bridge",
         "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.30.0/24", "rangeStart": "192.168.30.120",
                  "rangeEnd": "192.168.30.139", "gateway": "192.168.30.20"}]]}},
        {"type": "sbr"}
      ]
    }
---
apiVersion: v1
kind: Pod
metadata:
  name: db2
  annotations: {k8s.v1.cni.cncf.io/networks: storage-sbr}
spec:
  containers:
    - {name: db2, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
kubectl wait --for=condition=Ready pod/db2 --timeout=90s >/dev/null
