#!/usr/bin/env bash
# Task 1: a second IP pool, vxlan (10.44.0.0/16), that encapsulates in VXLAN, and a pod from it in each rack.
# The default pool keeps IP-in-IP, so both modes run side by side.
set -euo pipefail
calicoctl apply -f - >/dev/null <<'Y'
apiVersion: projectcalico.org/v3
kind: IPPool
metadata:
  name: vxlan
spec:
  cidr: 10.44.0.0/16
  blockSize: 26
  ipipMode: Never
  vxlanMode: Always
  natOutgoing: true
  nodeSelector: all()
Y
for p in va:w1 vb:w2; do
  kubectl run ${p%:*} --image=busybox:1.36.1 \
    --annotations='cni.projectcalico.org/ipv4pools=["vxlan"]' \
    --overrides="{\"spec\":{\"nodeName\":\"${p#*:}\"}}" -- sleep infinity >/dev/null
done
kubectl wait --for=condition=Ready pod/va pod/vb --timeout=120s >/dev/null
# Felix adds vxlan.calico and its routes within seconds: wait until va reaches vb
for _ in $(seq 1 30); do
  kubectl exec va -- ping -c 1 -W 1 "$(kubectl get pod vb -o jsonpath='{.status.podIP}')" >/dev/null 2>&1 && break; sleep 2
done
