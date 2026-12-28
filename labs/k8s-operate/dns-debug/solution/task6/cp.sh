#!/usr/bin/env bash
# Task 6: a node debugging pod on w1 (host namespaces, w1's file system at /host): chroot /host to use w1's own
# crictl (/opt/k3s/bin, pointed at k3s's containerd socket), find the web container's PID, read its network namespace and write it to w1's /root/answers/debug.
set -euo pipefail
# `labctl start --solved` runs this right after deploy: wait for the start script's setup (up to 8 minutes).
for _ in $(seq 1 240); do [ -f /var/lib/rancher/k3s/pyite-setup.done ] && break; sleep 2; done
[ -f /var/lib/rancher/k3s/pyite-setup.done ] || { echo "setup not finished after 8 min; /var/log/pyite-setup.log ends:" >&2; tail -40 /var/log/pyite-setup.log >&2; exit 1; }
kubectl get pods --no-headers -o custom-columns=N:.metadata.name 2>/dev/null | grep -q '^node-debugger-w1-' && exit 0
kubectl debug node/w1 --image=pyite.test/toolbox:1 --profile=sysadmin -- chroot /host sh -c '
  cr="/opt/k3s/bin/crictl -r unix:///run/k3s/containerd/containerd.sock"
  c=$($cr ps --name web -q | head -n 1)
  p=$($cr inspect -o go-template --template "{{.info.pid}}" "$c")
  mkdir -p /root/answers; touch /root/answers/debug; sed -i "/^web_netns=/d" /root/answers/debug
  echo "web_netns=$(readlink /proc/$p/ns/net)" >>/root/answers/debug
  sleep 600' </dev/null
for _ in $(seq 1 60); do
  [ -n "$(kubectl get pods --no-headers -o custom-columns=N:.metadata.name,S:.status.phase | awk '$1 ~ /^node-debugger-w1-/ && $2=="Running"')" ] && break; sleep 2
done
sleep 5
