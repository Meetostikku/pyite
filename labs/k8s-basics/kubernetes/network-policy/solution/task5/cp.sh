#!/usr/bin/env bash
# Task 5: pod backup on w1 in w1's own network namespace (a backup server on rack 1's LAN, 192.168.1.11:8080),
# and a policy that lets books send to the server LANs on TCP 8080, except the users' LAN.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: backup
  namespace: ledger
spec:
  nodeName: w1
  hostNetwork: true
  containers:
    - name: backup
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo backup > /www/index.html && exec httpd -f -p 8080 -h /www"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: books-egress-lan
  namespace: ledger
spec:
  podSelector:
    matchLabels: {app: books}
  policyTypes: [Egress]
  egress:
    - to:
        - ipBlock:
            cidr: 192.168.0.0/16
            except: [192.168.20.0/24]
      ports:
        - {protocol: TCP, port: 8080}
YAML
kubectl -n ledger wait --for=condition=Ready pod/backup --timeout=90s >/dev/null
for _ in $(seq 1 30); do
  kubectl -n ledger exec books -- wget -qO- -T2 http://192.168.1.11:8080/ 2>/dev/null | grep -q backup && break
  sleep 2
done
