#!/usr/bin/env bash
# Ticket 3: n1's bridge didn't masquerade, so probe's packets reached lab from 10.42.0.x, an address lab has no
# route back to. Turn ipMasq on, and start probe again so its sandbox is made with the new configuration.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for n1 to apply the tickets first.
for _ in $(seq 1 150); do [ -f /var/lib/rancher/k3s/pyite-tickets.done ] && break; sleep 2; done
f=/etc/cni/net.d/10-podnet.conflist
jq '.plugins[0].ipMasq = true' $f >$f.new && mv $f.new $f
kubectl -n reports get pod probe -o yaml | kubectl replace --force -f - >/dev/null
kubectl -n reports wait --for=condition=Ready pod/probe --timeout=120s >/dev/null
# One request, as the ticket's owner would test it (lab's web log then shows where it came from).
for _ in 1 2 3; do kubectl -n reports exec probe -- wget -qO- -T 3 http://192.168.10.20:8000/ >/dev/null 2>&1 && break; sleep 2; done
