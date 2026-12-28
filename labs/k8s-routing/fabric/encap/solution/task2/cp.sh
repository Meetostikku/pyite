#!/usr/bin/env bash
# Task 2: a third pool, cross (10.45.0.0/16), that uses VXLAN only between subnets (CrossSubnet), and a pod
# from it in each rack: cp and w1 share rack 1's LAN and route plainly, w2 is behind the fabric.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata:
  name: cross
spec:
  cidr: 10.45.0.0/16
  blockSize: 26
  ipipMode: Never
  vxlanMode: CrossSubnet
  natOutgoing: true
  nodeSelector: all()
Y
for p in xa:w1 xb:w2; do
  kubectl run ${p%:*} --image=busybox:1.36.1 \
    --annotations='cni.projectcalico.org/ipv4pools=["cross"]' \
    --overrides="{\"spec\":{\"nodeName\":\"${p#*:}\"}}" -- sleep infinity >/dev/null
done
kubectl wait --for=condition=Ready pod/xa pod/xb --timeout=120s >/dev/null
for _ in $(seq 1 30); do
  kubectl exec xa -- ping -c 1 -W 1 "$(kubectl get pod xb -o jsonpath='{.status.podIP}')" >/dev/null 2>&1 && break; sleep 2
done
