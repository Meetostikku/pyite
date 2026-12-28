#!/usr/bin/env bash
# Task 2: add portmap to the chain, and a pod web whose port 80 is published on n1 as hostPort 8080.
set -euo pipefail
cat >/etc/cni/net.d/10-pyite.conflist <<'JSON'
{
  "cniVersion": "1.1.0",
  "name": "pyite",
  "plugins": [
    {"type": "pyite-cni", "subnet": "10.42.0.0/24"},
    {"type": "tuning", "sysctl": {"net.core.somaxconn": "512"}},
    {"type": "portmap", "capabilities": {"portMappings": true}}
  ]
}
JSON
kubectl apply -f - >/dev/null <<'YAML'
apiVersion: v1
kind: Pod
metadata: {name: web}
spec:
  containers:
    - name: web
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo web > /www/index.html && exec httpd -f -p 80 -h /www"]
      ports: [{containerPort: 80, hostPort: 8080}]
YAML
kubectl wait --for=condition=Ready pod/web --timeout=90s >/dev/null
