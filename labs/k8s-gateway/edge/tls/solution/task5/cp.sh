#!/usr/bin/env bash
# Task 5: Service orders serves HTTPS itself; a BackendTLSPolicy makes the Gateway re-encrypt to it and check its
# certificate against the lab CA and the name orders.shop.svc; route orders sends /orders there.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
[ -f /root/certs/orders.shop.svc.crt ] || pyite-cert orders.shop.svc >/dev/null
kubectl -n shop create secret tls orders-cert --cert=/root/certs/orders.shop.svc.crt --key=/root/certs/orders.shop.svc.key \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n shop create configmap lab-ca --from-file=ca.crt=/opt/pyite/lab-ca/ca.crt --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl apply -f - >/dev/null <<'Y'
apiVersion: apps/v1
kind: Deployment
metadata: {name: orders, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: orders}}
  template:
    metadata: {labels: {app: orders}}
    spec:
      containers:
        - name: echo
          image: registry.k8s.io/gateway-api/echo-basic:v1.5.1
          env:
            - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
            - {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
            - {name: SERVICE_NAME, value: orders}
            - {name: TLS_SERVER_CERT, value: /certs/tls.crt}
            - {name: TLS_SERVER_PRIVKEY, value: /certs/tls.key}
          volumeMounts: [{name: certs, mountPath: /certs, readOnly: true}]
      volumes: [{name: certs, secret: {secretName: orders-cert}}]
---
apiVersion: v1
kind: Service
metadata: {name: orders, namespace: shop}
spec:
  selector: {app: orders}
  ports: [{name: https, port: 8443, targetPort: 8443}]
---
apiVersion: gateway.networking.k8s.io/v1
kind: BackendTLSPolicy
metadata: {name: orders-tls, namespace: shop}
spec:
  targetRefs: [{group: "", kind: Service, name: orders}]
  validation:
    caCertificateRefs: [{group: "", kind: ConfigMap, name: lab-ca}]
    hostname: orders.shop.svc
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata: {name: orders, namespace: shop}
spec:
  parentRefs: [{name: shared, namespace: infra, sectionName: shop-https}]
  hostnames: [shop.example]
  rules:
    - matches: [{path: {type: PathPrefix, value: /orders}}]
      backendRefs: [{name: orders, port: 8443}]
Y
kubectl -n shop rollout status deploy/orders --timeout=180s >/dev/null
