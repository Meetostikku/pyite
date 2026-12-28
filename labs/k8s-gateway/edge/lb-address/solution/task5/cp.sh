#!/usr/bin/env bash
# Task 5: drain the L2 lease holder with the label the policy excludes; the other rack 1 node takes the lease.
set -euo pipefail
# The lab sets up Cilium and the applications in the background after the nodes register: wait for it first.
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
# not done after 8 minutes: say so with the end of its log, before the 10-minute limit on a solution
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
h=$(kubectl -n kube-system get lease cilium-l2announce-infra.hello-lan -o jsonpath='{.spec.holderIdentity}')
[ -n "$h" ] || { echo "no holder for lease cilium-l2announce-infra.hello-lan" >&2; exit 1; }
kubectl label node "$h" pyite.io/l2-drain=true --overwrite >/dev/null
