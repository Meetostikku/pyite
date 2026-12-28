#!/usr/bin/env bash
# Task 1: install Calico from the manifest in /opt/pyite, with two changes: the IP pool is the cluster's
# 10.42.0.0/16 (the manifest's default, 192.168.0.0/16, is this fabric's server LANs), and calico-node finds
# its node address on eth1, the fabric side (eth0 is containerlab's management network).
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the API and all three nodes
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break; sleep 2; done
sed -e 's|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|' \
    -e 's|#   value: "192.168.0.0/16"|  value: "10.42.0.0/16"|' /opt/pyite/calico.yaml |
  awk '/^            - name: IP$/ { print "            - name: IP_AUTODETECTION_METHOD"
                                      print "              value: interface=eth1" } { print }' >/root/calico.yaml
kubectl apply --server-side -f /root/calico.yaml >/dev/null
kubectl -n kube-system rollout status daemonset/calico-node --timeout=480s >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=300s >/dev/null
