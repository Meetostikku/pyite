#!/usr/bin/env bash
# Ticket 3: the command in the header of /root/cluster.yaml leaves out wireguard.yaml, and revision 2 of the
# release was made with it: Helm renders only the files it is given, so encryption went back to the chart's
# default, off. Upgrade with every file of the install, and put the missing file back into the header.
set -euo pipefail
for _ in $(seq 1 300); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
sed -i 's|-f /opt/pyite/cilium/native.yaml -f /root/cluster.yaml|-f /opt/pyite/cilium/native.yaml -f /opt/pyite/cilium/wireguard.yaml -f /root/cluster.yaml|' /root/cluster.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/native.yaml -f /opt/pyite/cilium/wireguard.yaml -f /root/cluster.yaml >/dev/null
sleep 10   # let the DaemonSet start its rollout before waiting on it
kubectl -n kube-system rollout status ds/cilium --timeout=600s >/dev/null
for _ in $(seq 1 30); do
  p=$(kubectl -n kube-system get pod -l k8s-app=cilium --field-selector spec.nodeName=w1 -o name)
  kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg status 2>/dev/null | grep -q 'Peers: 2' && break; sleep 3
done
