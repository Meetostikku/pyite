#!/usr/bin/env bash
# Task 4: NodeLocal DNSCache in iptables mode on 169.254.20.10 (the manifest's three placeholders filled in as the
# Kubernetes documentation shows), and corp.example given to the cache too, as a stub domain in the kube-dns
# ConfigMap it reads: the cache sends names outside cluster.local to the node's resolver, not to CoreDNS.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl apply -f - <<'Y'
apiVersion: v1
kind: ConfigMap
metadata: {name: kube-dns, namespace: kube-system}
data:
  stubDomains: |
    {"corp.example": ["192.168.1.54"]}
Y
coredns=$(kubectl -n kube-system get svc kube-dns -o jsonpath='{.spec.clusterIP}')
sed -e "s/__PILLAR__LOCAL__DNS__/169.254.20.10/g; s/__PILLAR__DNS__DOMAIN__/cluster.local/g; s/__PILLAR__DNS__SERVER__/$coredns/g" \
  /opt/pyite/nodelocaldns.yaml >/root/nodelocaldns.yaml
kubectl apply -f /root/nodelocaldns.yaml
# a cache pod that started before the kube-dns ConfigMap existed reads it again on restart
kubectl -n kube-system rollout restart ds/node-local-dns
kubectl -n kube-system rollout status ds/node-local-dns --timeout=240s
