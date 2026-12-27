#!/usr/bin/env bash
# Task 3: namespace ledger (pod books behind Service books) closed by a default-deny policy, with DNS allowed
# for every pod in it; namespace guest with pod visitor, which no policy selects.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Namespace
metadata:
  name: ledger
---
apiVersion: v1
kind: Namespace
metadata:
  name: guest
---
apiVersion: v1
kind: Pod
metadata:
  name: books
  namespace: ledger
  labels: {app: books}
spec:
  nodeName: w2
  containers:
    - name: books
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo books > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata:
  name: books
  namespace: ledger
spec:
  selector: {app: books}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata:
  name: visitor
  namespace: guest
spec:
  nodeName: w1
  containers:
    - name: visitor
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: ledger
spec:
  podSelector: {}
  policyTypes: [Ingress, Egress]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: ledger
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress:
    - to:
        - namespaceSelector:
            matchLabels: {kubernetes.io/metadata.name: kube-system}
          podSelector:
            matchLabels: {k8s-app: kube-dns}
      ports:
        - {protocol: UDP, port: 53}
        - {protocol: TCP, port: 53}
YAML
kubectl -n ledger wait --for=condition=Ready pod/books --timeout=90s >/dev/null
kubectl -n guest wait --for=condition=Ready pod/visitor --timeout=90s >/dev/null
# kube-router writes the rules within a few seconds: wait until books resolves names through them.
for _ in $(seq 1 30); do
  kubectl -n ledger exec books -- nslookup web.default.svc.cluster.local 2>/dev/null | grep -q '^Address: 10\.43\.' && break
  sleep 2
done
