#!/usr/bin/env bash
# Task 2: traffic for spine1's capture: pod a (w1) asks web for its page 20 times, once a second, in the
# background, so spine1's capture (applied next, nodes go in name order) sees it.
set -euo pipefail
setsid nohup kubectl exec a -- sh -c 'for i in $(seq 1 20); do wget -qO- -T 2 http://web >/dev/null 2>&1; sleep 1; done' \
  >/dev/null 2>&1 </dev/null &
