#!/usr/bin/env bash
# Task 1 on n1: the server's backend becomes host-gw; restart k3s and then remove vxlan's device. n2 and n3 follow in
# their own scripts; a background job then makes the hop pods again once every node runs host-gw.
set -euo pipefail
echo "flannel-backend: host-gw" > /etc/rancher/k3s/config.yaml
if ip link show flannel.1 >/dev/null 2>&1 || ! grep -q host-gw /var/lib/rancher/k3s/agent/etc/flannel/net-conf.json 2>/dev/null; then
  pyite-k3s restart </dev/null >/dev/null
  sleep 3
  ip link del flannel.1 2>/dev/null || true
  sleep 5
fi
for _ in $(seq 1 90); do kubectl get nodes >/dev/null 2>&1 && break; sleep 2; done
pgrep -f "pyite-repod host-gw" >/dev/null || setsid nohup pyite-repod host-gw >/var/log/pyite-repod.log 2>&1 </dev/null &
