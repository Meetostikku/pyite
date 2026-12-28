#!/usr/bin/env bash
# Task 1 on n2: Multus in front of flannel's list, as on n1. The multus-kubeconfig DaemonSet (applied on n1) writes
# the kubeconfig Multus uses here as well; wait for it.
set -euo pipefail
for _ in $(seq 1 120); do [ -s /etc/cni/net.d/multus.d/multus.kubeconfig ] && break; sleep 2; done
d=/var/lib/rancher/k3s/agent/etc/cni/net.d
cp /opt/cni/bin/multus /opt/cni/bin/macvlan /opt/k3s/bin/
jq -n --slurpfile flannel $d/10-flannel.conflist '{cniVersion: "1.0.0", name: "multus-cni-network", type: "multus",
  kubeconfig: "/etc/cni/net.d/multus.d/multus.kubeconfig", cniDir: "/var/lib/cni/multus",
  binDir: "/opt/k3s/bin", delegates: $flannel}' > $d/00-multus.conf
