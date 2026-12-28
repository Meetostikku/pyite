#!/usr/bin/env bash
# Task 3: cluster B's Gateway is served by the Envoy of the node the request entered, b-w:
# the cilium-envoy DaemonSet's pod there.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 10 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
mkdir -p /root/answers
ans() { touch /root/answers/walk; sed -i "/^$1=/d" /root/answers/walk; echo "$1=$2" >>/root/answers/walk; }
ans gateway "$(kubectl -n kube-system get pods -l k8s-app=cilium-envoy --field-selector spec.nodeName=b-w -o jsonpath='{.items[0].metadata.name}')"
