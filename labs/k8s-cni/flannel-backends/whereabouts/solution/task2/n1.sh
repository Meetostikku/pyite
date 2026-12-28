#!/usr/bin/env bash
# Task 2: NADs rack-local (host-local) and rack (Whereabouts) on the rack LAN; a pod of each on n1 and on n2; the
# host-local pair (which share an address) deleted again, the Whereabouts pair kept.
set -euo pipefail
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: rack-local}
spec:
  config: |
    {"cniVersion": "1.0.0", "name": "rack-local", "type": "macvlan", "master": "eth1", "mode": "bridge",
     "ipam": {"type": "host-local", "ranges": [[{"subnet": "192.168.10.0/24", "rangeStart": "192.168.10.220",
              "rangeEnd": "192.168.10.229"}]]}}
---
apiVersion: k8s.cni.cncf.io/v1
kind: NetworkAttachmentDefinition
metadata: {name: rack}
spec:
  config: |
    {"cniVersion": "1.0.0", "name": "rack", "type": "macvlan", "master": "eth1", "mode": "bridge",
     "ipam": {"type": "whereabouts", "range": "192.168.10.0/24", "range_start": "192.168.10.200",
              "range_end": "192.168.10.209"}}
YAML
pod() {
  kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $1
  annotations: {k8s.v1.cni.cncf.io/networks: $3}
spec:
  nodeName: $2
  containers:
    - {name: c, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
}
pod rack-a n1 rack
pod rack-b n2 rack
kubectl wait --for=condition=Ready pod/rack-a pod/rack-b --timeout=150s >/dev/null
