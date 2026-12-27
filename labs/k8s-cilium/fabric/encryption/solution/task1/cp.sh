#!/usr/bin/env bash
# Task 1: pings from a (w1) to b (w2) for spine1's capture, applied next (nodes go in name order).
set -euo pipefail
# Safe to re-apply: with WireGuard on (Task 2), there is no plain capture to make any more.
[ "$(kubectl -n kube-system get cm cilium-config -o jsonpath='{.data.enable-wireguard}')" = true ] && exit 0
b=$(kubectl get pod b -o jsonpath='{.status.podIP}')
setsid nohup kubectl exec a -- ping -c 20 "$b" >/dev/null 2>&1 </dev/null &
