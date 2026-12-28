#!/usr/bin/env bash
# Task 1 on an agent: the same helper (no server setting here); k3s's flannel takes wireguard-native from n1.
set -euo pipefail
for _ in $(seq 1 90); do curl -sk -m 2 -o /dev/null https://192.168.10.10:6443/ && break; sleep 2; done
if ! grep -q wireguard /var/lib/rancher/k3s/agent/etc/flannel/net-conf.json 2>/dev/null || ! ip link show flannel-wg >/dev/null 2>&1; then
  flannel-backend wireguard-native </dev/null >/dev/null
fi
