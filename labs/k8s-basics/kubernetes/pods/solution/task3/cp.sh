#!/usr/bin/env bash
# Task 3: pod hostdns on w1 in the node's network namespace, with the cluster DNS (ClusterFirstWithHostNet).
set -euo pipefail
kubectl apply -f - <<'YAML'
apiVersion: v1
kind: Pod
metadata:
  name: hostdns
spec:
  nodeName: w1
  hostNetwork: true
  dnsPolicy: ClusterFirstWithHostNet
  containers:
    - name: shell
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
YAML
kubectl wait --for=condition=Ready pod/hostdns --timeout=90s >/dev/null
# CoreDNS may still be starting on a fresh cluster: wait up to 60 s for the lookup to answer.
for _ in $(seq 1 30); do
  kubectl exec hostdns -- nslookup kubernetes.default.svc.cluster.local 2>/dev/null | grep -q '10\.43\.0\.1$' && break
  sleep 2
done
