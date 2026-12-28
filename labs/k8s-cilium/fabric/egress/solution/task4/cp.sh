#!/usr/bin/env bash
# Task 4: the policy. Wait until w1's agent has pay's address in its egress map, then until pay reaches the partner.
set -euo pipefail
for _ in $(seq 1 60); do   # the restarted operator registers the policy's resource type
  kubectl get crd ciliumegressgatewaypolicies.cilium.io >/dev/null 2>&1 && break; sleep 2
done
kubectl apply -f /root/k8s/egress-policy.yaml >/dev/null
ip=$(kubectl -n billing get pod pay -o jsonpath='{.status.podIP}')
p=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
for _ in $(seq 1 60); do
  kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg bpf egress list 2>/dev/null | grep -q "^$ip " && break; sleep 2
done
for _ in $(seq 1 30); do
  kubectl -n billing exec pay -- wget -qO- -T 2 http://192.168.20.100:8080/ >/dev/null 2>&1 && break; sleep 2
done
