#!/usr/bin/env bash
# Task 5: the rules of Ingress paths as HTTPRoute paths-gw, for paths-gw.example on gw's http listener.
set -euo pipefail
kubectl apply -f - <<'YAML' >/dev/null
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: paths-gw
spec:
  parentRefs:
    - {name: gw, sectionName: http}
  hostnames: [paths-gw.example]
  rules:
    - matches:
        - path: {type: Exact, value: /api}
      backendRefs:
        - {name: files, port: 80}
    - matches:
        - path: {type: PathPrefix, value: /shop}
      backendRefs:
        - {name: files, port: 80}
YAML
