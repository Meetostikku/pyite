#!/usr/bin/env bash
# Task 5: k3s's CoreDNS imports the keys of ConfigMap coredns-custom: *.override inside its .:53 block,
# *.server as server blocks of their own. Log every query, and forward corp.example to client's DNS server.
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: ConfigMap
metadata:
  name: coredns-custom
  namespace: kube-system
data:
  log.override: |
    log
  corp.server: |
    corp.example:53 {
      log
      errors
      forward . 192.168.20.100
    }
YAML
# Start CoreDNS again so it reads the new files now, and wait until the new pod answers.
kubectl -n kube-system rollout restart deploy/coredns >/dev/null
kubectl -n kube-system rollout status deploy/coredns --timeout=120s >/dev/null
for _ in $(seq 1 30); do
  kubectl exec cli -- nslookup app.corp.example 2>/dev/null | grep -q '^Address: 192.168.20.100' && break
  sleep 2
done
