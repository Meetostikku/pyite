#!/usr/bin/env bash
# Task 1 on an agent: restart k3s and then remove vxlan's device; its flannel takes host-gw from the server (n1).
set -euo pipefail
for _ in $(seq 1 90); do curl -sk -m 2 -o /dev/null https://192.168.10.10:6443/ && break; sleep 2; done
if ip link show flannel.1 >/dev/null 2>&1 || ! grep -q host-gw /var/lib/rancher/k3s/agent/etc/flannel/net-conf.json 2>/dev/null; then
  pyite-k3s restart </dev/null >/dev/null
  sleep 3
  ip link del flannel.1 2>/dev/null || true
fi
