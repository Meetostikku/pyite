#!/usr/bin/env bash
# Task 3: one request from pod a (w1) to the web Service, whose pods are on w2.
set -euo pipefail
kubectl exec a -- wget -qO- -T 3 http://web >/dev/null
sleep 3
