#!/usr/bin/env bash
# Task 2: find the largest ping payload from cli to w2's web pod with Don't Fragment set, and record it in ConfigMap pod-mtu.
set -euo pipefail
kubectl wait --for=condition=Ready pod/cli --timeout=90s >/dev/null
P=$(crictl inspectp $(crictl pods --name '^cli$' --state ready -q) | jq .info.pid)
W2=$(kubectl get pods -l app=web --field-selector spec.nodeName=w2 -o jsonpath='{.items[0].status.podIP}')
# The first pings after the pods start can be lost while the neighbor entries settle: warm the path up first.
for _ in $(seq 1 15); do nsenter -t "$P" -n ping -c1 -W1 "$W2" >/dev/null 2>&1 && break; sleep 2; done
L=
for S in $(seq 9400 9460); do
  if nsenter -t "$P" -n ping -c1 -W2 -M do -s "$S" "$W2" >/dev/null 2>&1; then L=$S; fi
done
[ -n "$L" ] || { echo "no DF ping from cli to $W2 got an answer" >&2; exit 1; }
kubectl delete configmap pod-mtu --ignore-not-found >/dev/null
kubectl create configmap pod-mtu --from-literal=largest="$L" >/dev/null
