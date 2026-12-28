#!/usr/bin/env bash
# Task 4: b's endpoint ID from the agent's endpoint list (the one with label role=server), then its policy map.
# </dev/null on each cilium-dbg: its crictl exec -i would read the rest of this script from bash -s's stdin.
set -euo pipefail
id=
for _ in $(seq 1 30); do
  id=$(cilium-dbg endpoint list -o json </dev/null 2>/dev/null | jq -r '.[] | select(any(.status.identity.labels[]?; . == "k8s:role=server")) | .id' | head -n 1) || true
  [ -n "$id" ] && break; sleep 2
done
cilium-dbg bpf policy get "$id" </dev/null >/root/b-policy.txt
