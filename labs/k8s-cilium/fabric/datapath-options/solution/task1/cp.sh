#!/usr/bin/env bash
# Task 1: the perf pods (client on w1, server on w2) and an iperf3 run of 200 MB (-n 200M) across the racks, on veth.
set -euo pipefail
# Safe to re-apply: a run already saved is kept (repeating this upgrade later in the lab would undo later states).
[ "$(grep -cE 'bits/sec.*receiver' /root/run-veth.txt 2>/dev/null)" -ge 3 ] && exit 0
kubectl apply -f /root/k8s/perf.yaml >/dev/null
kubectl wait --for=condition=Ready pod/perf-server pod/perf-client --timeout=300s >/dev/null
s=$(kubectl get pod perf-server -o jsonpath='{.status.podIP}')
for i in 1 2 3; do kubectl exec perf-client -- iperf3 -c "$s" -n 200M; done >/root/run-veth.txt   # three runs, one after the other
