#!/usr/bin/env bash
# w1: the cluster's Kubernetes agent (k3s defaults), cluster traffic on eth1 (192.168.1.11). The web pod runs here.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.11/24 dev eth1

# cgroup v2: move this node's processes into a child cgroup and hand the controllers down (as cp).
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi
mount --make-rshared /

printf 'nameserver 192.168.1.53\n' >/etc/pyite-resolv.conf
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  registry.k8s.io:
    endpoint: ["http://192.168.1.5:5000"]
  pyite.test:
    endpoint: ["http://192.168.1.5:5000"]
Y

# k3s can exit on a loaded machine (#1618): pyite-keep starts it again (as on cp).
mkdir -p /usr/local/bin
cat >/usr/local/bin/pyite-keep.new <<'KEEP'
#!/bin/sh
log=/var/log/pyite-keep.log; n=0; since=$(date +%s)
while :; do
  "$@"; rc=$?
  [ -e /run/pyite-keep.stop ] && { echo "$(date '+%F %T') $1 exited rc=$rc; /run/pyite-keep.stop is there, left down" >>$log; exit $rc; }
  now=$(date +%s); [ $((now - since)) -gt 300 ] && { n=0; since=$now; }
  n=$((n + 1)); echo "$(date '+%F %T') $1 exited rc=$rc, restart #$n" >>$log
  [ $n -gt 5 ] && { echo "$(date '+%F %T') $1 exited 6 times within 5 minutes: giving up" >>$log; exit $rc; }
  sleep 3
done
KEEP
chmod 755 /usr/local/bin/pyite-keep.new && mv -f /usr/local/bin/pyite-keep.new /usr/local/bin/pyite-keep
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=512MiB setsid nohup pyite-keep k3s agent --server https://192.168.1.10:6443 --node-ip 192.168.1.11 --flannel-iface eth1 \
    --token pyite-lab-join --resolv-conf /etc/pyite-resolv.conf --disable-default-registry-endpoint \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi
