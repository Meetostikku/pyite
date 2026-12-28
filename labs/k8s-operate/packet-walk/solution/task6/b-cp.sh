#!/usr/bin/env bash
# Task 6: the shop pod's MTU (no tunnel headers) and the security identity Cilium gave it from its labels.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 10 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
mkdir -p /root/answers
ans() { touch /root/answers/walk; sed -i "/^$1=/d" /root/answers/walk; echo "$1=$2" >>/root/answers/walk; }
ans identity "$(kubectl -n store get cep "$(kubectl -n store get pod -l app=shop -o jsonpath='{.items[0].metadata.name}')" -o jsonpath='{.status.identity.id}')"
ans mtu "$(kubectl -n store exec deploy/shop -- cat /sys/class/net/eth0/mtu)"
