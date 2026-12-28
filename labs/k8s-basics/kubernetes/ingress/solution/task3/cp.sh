#!/usr/bin/env bash
# Task 3: HTTPS on the Gateway. Traefik gets an entry point on :443 and its Service port 443 (the manifest in
# /opt/pyite/traefik.yaml has only port 80), a self-signed certificate for secure.example goes into Secret
# secure-example, and Gateway gw gets an HTTPS listener with HTTPRoute secure to Service web.
set -euo pipefail
if ! kubectl -n traefik get deployment traefik -o jsonpath='{.spec.template.spec.containers[0].args}' | grep -q 'entrypoints.websecure.address'; then
  kubectl -n traefik patch deployment traefik --type json -p '[
    {"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--entrypoints.websecure.address=:443"},
    {"op":"add","path":"/spec/template/spec/containers/0/ports/-","value":{"name":"websecure","containerPort":443}}]' >/dev/null
fi
if ! kubectl -n traefik get service traefik -o jsonpath='{.spec.ports[*].port}' | grep -qw 443; then
  kubectl -n traefik patch service traefik --type json -p '[
    {"op":"add","path":"/spec/ports/-","value":{"name":"websecure","port":443,"targetPort":443,"protocol":"TCP"}}]' >/dev/null
fi
kubectl -n traefik rollout status deployment/traefik --timeout=120s >/dev/null
mkdir -p /root/tls
if [ ! -s /root/tls/secure.example.crt ]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 \
    -subj /CN=secure.example -addext subjectAltName=DNS:secure.example \
    -keyout /root/tls/secure.example.key -out /root/tls/secure.example.crt </dev/null 2>/dev/null
fi
kubectl create secret tls secure-example --cert=/root/tls/secure.example.crt --key=/root/tls/secure.example.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl apply -f - <<'YAML' >/dev/null
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gw
spec:
  gatewayClassName: traefik
  listeners:
    - {name: http, protocol: HTTP, port: 80}
    - name: https
      protocol: HTTPS
      port: 443
      hostname: secure.example
      tls:
        mode: Terminate
        certificateRefs:
          - {kind: Secret, name: secure-example}
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: secure
spec:
  parentRefs:
    - {name: gw, sectionName: https}
  hostnames: [secure.example]
  rules:
    - backendRefs:
        - {name: web, port: 80}
YAML
# wait up to 60 s for Traefik to program the new listener
for _ in $(seq 1 30); do
  [ "$(kubectl get gateway gw -o jsonpath='{.status.listeners[?(@.name=="https")].conditions[?(@.type=="Programmed")].status}' 2>/dev/null)" = True ] && break
  sleep 2
done
