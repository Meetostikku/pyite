#!/usr/bin/env bash
# Ticket 1: Service shop selected tier=frontend, a label no pod carries; its pods are tier=web.
set -euo pipefail
kubectl patch service shop --type=merge -p '{"spec":{"selector":{"app":"shop","tier":"web"}}}' >/dev/null
sleep 3
