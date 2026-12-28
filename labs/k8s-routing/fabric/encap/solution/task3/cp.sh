#!/usr/bin/env bash
# Task 3: the default pool without encapsulation (the vxlan and cross pools keep theirs). Inside a rack that
# still works (the nodes share a LAN); across racks the fabric has no route to any pod block yet, which is the
# next steps' job. Pod c names its pool: with three pools on cp, Calico could otherwise take any of them.
set -euo pipefail
calicoctl patch ippool default-ipv4-ippool -p '{"spec":{"ipipMode":"Never","vxlanMode":"Never"}}' >/dev/null
for _ in $(seq 1 30); do ip route | grep -q "dev tunl0" || break; sleep 2; done
kubectl run c --image=busybox:1.36.1 --annotations='cni.projectcalico.org/ipv4pools=["default-ipv4-ippool"]' \
  --overrides='{"spec":{"nodeName":"cp"}}' -- sleep infinity >/dev/null
kubectl wait --for=condition=Ready pod/c --timeout=120s >/dev/null
# Felix and BIRD rewrite the routes within seconds: wait until c reaches a again
for _ in $(seq 1 30); do
  kubectl exec c -- ping -c 1 -W 1 "$(kubectl get pod a -o jsonpath='{.status.podIP}')" >/dev/null 2>&1 && break; sleep 2
done
