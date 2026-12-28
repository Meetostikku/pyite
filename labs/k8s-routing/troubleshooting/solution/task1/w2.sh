#!/usr/bin/env bash
# Ticket 1: w2's containerd mirrored quay.io to a port nothing listens on, so calico-node never got its images.
# k3s reads registries.yaml only when it starts: fix the file, then restart k3s (and its containerd).
set -euo pipefail
sed -i 's|http://192.168.1.5:5050|http://192.168.1.5:5000|' /etc/rancher/k3s/registries.yaml
pkill -f "k3s agent" || true
pkill -f "containerd -c /var/lib/rancher/k3s" || true
for _ in $(seq 1 30); do pgrep -f "k3s agent" >/dev/null || break; sleep 1; done
# start k3s again as the node's setup does (pyite-keep restarts it if it exits; the setup script itself is
# taken off the node in a troubleshooting lab, #1854)
GOMEMLIMIT=512MiB setsid nohup pyite-keep k3s agent --disable-default-registry-endpoint --server https://192.168.1.10:6443 --node-ip 192.168.2.12 \
  --token pyite-lab-join --node-label topology.kubernetes.io/zone=rack2 \
  --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
  >>/var/log/k3s.log 2>&1 </dev/null &
# wait for calico-node to run on w2 (and so for w2 to go Ready)
for _ in $(seq 1 80); do k3s crictl ps --name calico-node --state running -q 2>/dev/null | grep -q . && break; sleep 3; done
sleep 15
