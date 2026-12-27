#!/usr/bin/env bash
# Task 4: the backend the Gateway sends to, the shop pod's address in the EndpointSlice.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 10 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
mkdir -p /root/answers
ans() { touch /root/answers/walk; sed -i "/^$1=/d" /root/answers/walk; echo "$1=$2" >>/root/answers/walk; }
ans backend_ip "$(kubectl -n store get pod -l app=shop -o jsonpath='{.items[0].status.podIP}')"
