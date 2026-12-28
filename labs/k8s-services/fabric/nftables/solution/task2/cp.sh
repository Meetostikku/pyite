#!/usr/bin/env bash
# Task 2: the control plane's kube-proxy in nftables mode: a k3s drop-in that appends the flag, then k3s restarted with it.
set -euo pipefail
cat >/etc/rancher/k3s/config.yaml.d/50-proxy-mode.yaml <<'Y'
kube-proxy-arg+: [proxy-mode=nftables]
Y
# safe twice: restart only when the running kube-proxy has no nftables table yet
if ! nft list table ip kube-proxy >/dev/null 2>&1; then
  pkill -f '^k3s (server|agent)' || true
  for _ in $(seq 1 60); do pgrep -f '^k3s (server|agent)' >/dev/null || break; sleep 1; done
  bash /pyite-init.sh </dev/null   # not the rest of this script, which labctl sends on stdin
fi
# kube-proxy has programmed the Services once web's ClusterIP is in its map
for _ in $(seq 1 60); do nft list map ip kube-proxy service-ips 2>/dev/null | grep -q 'default/web/' && break; sleep 2; done
