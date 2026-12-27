#!/usr/bin/env bash
# n1: a one-node k3s cluster with NO network plugin (flannel and the policy controller are off), so its pods
# wait for the CNI configuration you write in /etc/cni/net.d and the plugins in /opt/cni/bin.
# eth1 192.168.10.10 is the cluster LAN to lab; eth2 is the storage LAN that Multus attaches pods to.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.10.10/24 dev eth1
ip link set eth2 up
sysctl -qw net.ipv4.ip_forward=1
mkdir -p /etc/cni/net.d

# cgroup v2 allows controllers only on cgroups with no processes of their own: move this node's processes
# into a child cgroup "init" and hand the controllers down to the kubelet, as the rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Start k3s unless it is already running. It logs to /var/log/k3s.log. With --flannel-backend=none k3s leaves
# containerd on its CNI defaults: configurations in /etc/cni/net.d, plugins in /opt/cni/bin. gateway-api-crd's
# Helm job needs an image that isn't in pyite/kube (#1480).
# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later, so the cluster comes back
# instead of staying down. Each exit goes to /var/log/pyite-keep.log ("k3s exited rc=N, restart #M"); after 5
# exits within 5 minutes it gives up, so a broken configuration still fails loudly, and touching
# /run/pyite-keep.stop makes it leave k3s down. Its command line still holds "k3s server" / "k3s agent", so the
# pgrep and pkill lines in this lab's scripts see it.
mkdir -p /usr/local/bin
cat >/usr/local/bin/pyite-keep <<'KEEP'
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
chmod 755 /usr/local/bin/pyite-keep

# GOMEMLIMIT is Go's soft memory limit (go.dev/doc/gc-guide): k3s collects garbage harder before it grows past
# it, so a lab on a full machine is less likely to be the one the kernel's out-of-memory killer picks (#1618).
if ! pgrep -f "k3s server" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --node-ip 192.168.10.10 --flannel-backend=none --disable-network-policy \
    --cluster-cidr 10.42.0.0/16 --service-cidr 10.43.0.0/16 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
    --kube-cloud-controller-manager-arg leader-elect=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Return only once the API server answers, the default service account exists (pods are refused until it does)
# and n1 has registered (#1558): on a busy or slow machine k3s takes minutes to start, and the lab counts as
# started when this script ends. Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 1 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
