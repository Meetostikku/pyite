#!/usr/bin/env bash
# Task 3: one web pod on w2 fails its readiness probe: its endpoint stays in the slice, not ready, not serving.
set -euo pipefail
out() { kubectl get endpointslice -l kubernetes.io/service-name=web -o jsonpath='{range .items[*].endpoints[*]}{.targetRef.name} {.conditions.ready} {.conditions.serving} {.conditions.terminating}{"\n"}{end}' | awk '$2=="false" && $3=="false" && $4=="false"' | grep -c . || true; }
# safe twice: decide by the file itself, not by the slice, where a pod that is still starting also shows not ready (#1810)
gone=
for p in $(kubectl get pod -l app=web --field-selector spec.nodeName=w2 -o name | sort); do
  kubectl exec "$p" -- test -e /www/ready 2>/dev/null || { gone=$p; break; }
done
if [ -z "$gone" ]; then
  kubectl wait --for=condition=Ready pod -l app=web --timeout=180s >/dev/null
  p=$(kubectl get pod -l app=web --field-selector spec.nodeName=w2 -o name | sort | head -1)
  kubectl exec "$p" -- rm -f /www/ready
fi
for _ in $(seq 1 60); do [ "$(out)" = 1 ] && exit 0; sleep 2; done
echo "no web endpoint went out of rotation within 120 s" >&2; exit 1
