#!/usr/bin/env bash
# Task 1 on n1: switch the server to wireguard-native (the helper writes the setting, removes vxlan's and host-gw's
# leftovers and restarts k3s); a background job makes the hop pods again once every node runs it.
set -euo pipefail
if ! grep -q wireguard /var/lib/rancher/k3s/agent/etc/flannel/net-conf.json 2>/dev/null || ! ip link show flannel-wg >/dev/null 2>&1; then
  flannel-backend wireguard-native </dev/null >/dev/null
  sleep 5
fi
for _ in $(seq 1 90); do kubectl get nodes >/dev/null 2>&1 && break; sleep 2; done
pgrep -f "pyite-repod wireguard" >/dev/null || setsid nohup pyite-repod wireguard >/var/log/pyite-repod.log 2>&1 </dev/null &
