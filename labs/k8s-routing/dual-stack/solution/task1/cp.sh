#!/usr/bin/env bash
# Task 1: install Calico for both families from the manifest in /opt/pyite: the CNI plugin asks calico-ipam for an
# IPv4 and an IPv6 address, calico-node finds both node addresses on eth1, Felix handles IPv6, and the two default
# pools are the cluster's 10.42.0.0/16 and 2001:db8:42::/56, with no encapsulation. Then Calico's IPv4 BGP (the
# leaves already have their side) and the three pods.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the API and all three nodes
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break; sleep 2; done
sed -e 's|"type": "calico-ipam"|"type": "calico-ipam", "assign_ipv4": "true", "assign_ipv6": "true"|' \
    -e 's|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|' \
    -e 's|#   value: "192.168.0.0/16"|  value: "10.42.0.0/16"|' /opt/pyite/calico.yaml |
  awk '/^            - name: IP$/ {
         print "            - name: IP_AUTODETECTION_METHOD"; print "              value: interface=eth1"
         print "            - name: IP6"; print "              value: autodetect"
         print "            - name: IP6_AUTODETECTION_METHOD"; print "              value: interface=eth1"
         print "            - name: CALICO_IPV6POOL_CIDR"; print "              value: 2001:db8:42::/56" }
       /^            - name: (FELIX_IPV6SUPPORT|CALICO_IPV4POOL_IPIP)$/ { print; want = $3; next }
       want == "FELIX_IPV6SUPPORT" { print "              value: \"true\""; want = ""; next }
       want == "CALICO_IPV4POOL_IPIP" { print "              value: \"Never\""; want = ""; next }
       { print }' >/root/calico.yaml
kubectl apply --server-side -f /root/calico.yaml >/dev/null
for _ in $(seq 1 60); do calicoctl get ippool default-ipv6-ippool >/dev/null 2>&1 && break; sleep 3; done
calicoctl apply -f /root/calico-bgp.yaml >/dev/null
kubectl -n kube-system rollout status daemonset/calico-node --timeout=480s >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=300s >/dev/null
kubectl apply -f /root/pods.yaml >/dev/null
kubectl wait --for=condition=Ready pod/a pod/b pod/c --timeout=180s >/dev/null
