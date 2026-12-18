#!/usr/bin/env bash
# Task 3: only nodes that run a web pod announce web-lb, and the client's source address is kept.
set -euo pipefail
kubectl patch service web-lb -p '{"spec":{"externalTrafficPolicy":"Local"}}' >/dev/null
