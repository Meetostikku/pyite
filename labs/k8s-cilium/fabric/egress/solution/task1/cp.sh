#!/usr/bin/env bash
# Task 1: namespace billing and pod pay on w1, then pay's calls to the partner for leaf2's capture (applied after
# cp: nodes go in name order). The partner's firewall drops them: each wget gives up after 2 s.
set -euo pipefail
kubectl apply -f /root/k8s/billing.yaml >/dev/null
kubectl -n billing wait --for=condition=Ready pod/pay --timeout=180s >/dev/null
# Safe to re-apply: with the egress gateway on (Task 2), the "before" traffic can't be made any more.
[ "$(kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.enable-egress-gateway}')" = true ] && exit 0
setsid nohup kubectl -n billing exec pay -- sh -c 'for i in $(seq 1 12); do wget -qO- -T 2 http://192.168.20.100:8080/; sleep 1; done' \
  >/dev/null 2>&1 </dev/null &
