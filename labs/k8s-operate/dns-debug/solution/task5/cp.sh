#!/usr/bin/env bash
# Task 5: an ephemeral container with the toolbox in the web pod (it has no shell of its own), and the port the
# echo server listens on, read with ss in the pod's network namespace.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
p=$(kubectl -n shop get pod -l app=web -o jsonpath='{.items[0].metadata.name}')
if ! kubectl -n shop get pod "$p" -o jsonpath='{.spec.ephemeralContainers[*].name}' | grep -qw dbg; then
  kubectl -n shop debug "$p" --image=pyite.test/toolbox:1 --target=web --profile=netadmin -c dbg -- sleep 3600 </dev/null
fi
for _ in $(seq 1 60); do
  [ "$(kubectl -n shop get pod "$p" -o jsonpath='{.status.ephemeralContainerStatuses[?(@.name=="dbg")].state.running}')" ] && break; sleep 2
done
port=$(kubectl -n shop exec "$p" -c dbg -- ss -Htln </dev/null | awk '{print $4}' | sed 's/.*://' | sort -n | head -n 1)
mkdir -p /root/answers
touch /root/answers/debug; sed -i '/^web_port=/d' /root/answers/debug; echo "web_port=$port" >>/root/answers/debug
