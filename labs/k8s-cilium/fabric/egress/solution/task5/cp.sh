#!/usr/bin/env bash
# Task 5: pay's calls again, and pod a's (namespace default, also on w1), for leaf2's second capture.
set -euo pipefail
setsid nohup kubectl -n billing exec pay -- sh -c 'for i in $(seq 1 12); do wget -qO- -T 2 http://192.168.20.100:8080/; sleep 1; done' \
  >/dev/null 2>&1 </dev/null &
setsid nohup kubectl exec a -- sh -c 'for i in $(seq 1 6); do wget -qO- -T 2 http://192.168.20.100:8080/; sleep 2; done' \
  >/dev/null 2>&1 </dev/null &
