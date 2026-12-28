#!/usr/bin/env bash
# Task 2 only reads the agent's state (cilium-dbg status): nothing to change. Wait until w1's agent answers.
set -euo pipefail
for _ in $(seq 1 60); do kubectl -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg status >/dev/null 2>&1 && break; sleep 3; done
