#!/usr/bin/env bash
# Task 5: the identifier on east-to-west packets from the client is the client's security identity, which the
# capture on fabric shows; written here from the CiliumEndpoint.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
mkdir -p /root/answers
echo "vni=$(kubectl -n shop get cep $(kubectl -n shop get pod -l app=client -o jsonpath={.items[0].metadata.name}) -o jsonpath='{.status.identity.id}')" >>/root/answers/mesh
