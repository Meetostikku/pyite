#!/usr/bin/env bash
# Task 1: Calico from the operator - the Installation (this cluster's pool, eth1 as each node's address), Goldmane
# and Whisker - then wait until the operator reports all three Available.
set -euo pipefail
kubectl get installation default >/dev/null 2>&1 || kubectl create -f - >/dev/null <<'Y'
apiVersion: operator.tigera.io/v1
kind: Installation
metadata: {name: default}
spec:
  registry: quay.io/
  calicoNetwork:
    ipPools:
      - name: default-ipv4-ippool
        cidr: 10.42.0.0/16
        blockSize: 26
        encapsulation: VXLANCrossSubnet
        natOutgoing: Enabled
        nodeSelector: all()
    nodeAddressAutodetectionV4:
      interface: eth1
---
apiVersion: operator.tigera.io/v1
kind: Goldmane
metadata: {name: default}
---
apiVersion: operator.tigera.io/v1
kind: Whisker
metadata: {name: default}
Y
for t in calico goldmane whisker; do
  for _ in $(seq 1 120); do
    kubectl wait --for=condition=Available tigerastatus/$t --timeout=10s >/dev/null 2>&1 && break
    sleep 5
  done
done
for n in shop dev; do kubectl wait --for=condition=Ready pod --all -n $n --timeout=240s >/dev/null || true; done
