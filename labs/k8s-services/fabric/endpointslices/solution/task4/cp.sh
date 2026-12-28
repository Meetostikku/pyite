#!/usr/bin/env bash
# Task 4: delete one ready web pod on w1; it drains for up to 14 minutes (its preStop hook) while it still serves.
set -euo pipefail
slice() { kubectl get endpointslice -l kubernetes.io/service-name=web -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name} {.nodeName} {.conditions.ready} {.conditions.terminating}{"\n"}{end}'; }
if ! slice | grep -q ' true$'; then   # safe twice: only when no pod is terminating yet
  p=$(slice | awk '$2=="w1" && $3=="true" {print $1}' | sort | head -1)
  kubectl delete pod "$p" --wait=false >/dev/null
fi
for _ in $(seq 1 30); do slice | grep -q ' true$' && break; sleep 1; done
# the Deployment replaces the pod at once: wait for six endpoints that are not terminating again
for _ in $(seq 1 60); do [ "$(slice | grep -c ' false$')" -ge 6 ] && break; sleep 2; done
