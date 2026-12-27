#!/usr/bin/env bash
# Ticket 2: rack 1's BGPPeer named leaf2's AS number, so leaf1 refused the sessions from cp and w1.
set -euo pipefail
# cp's background set-up creates the BGPPeers once Calico is installed; on a loaded machine that takes minutes
# (#1960): wait for it, up to 9 minutes (a solution script gets 10), and say so if it never finishes
for _ in $(seq 1 270); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
if [ ! -f /var/lib/rancher/k3s/pyite-tickets.done ]; then
  echo "task2: cp's set-up did not finish in 9 minutes: $(cat /var/log/pyite-tickets.log 2>/dev/null)" >&2
  exit 1
fi
for _ in $(seq 1 30); do calicoctl get bgppeer rack1-leaf >/dev/null 2>&1 && break; sleep 2; done
calicoctl patch bgppeer rack1-leaf -p '{"spec":{"asNumber":65101}}' >/dev/null
sleep 15
