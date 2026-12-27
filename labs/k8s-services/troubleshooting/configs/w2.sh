#!/usr/bin/env bash
# w2: Kubernetes worker (k3s) in rack2, cluster traffic on eth1 (192.168.2.12), gateway 192.168.2.1 on its leaf.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.2.12/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.2.1
ip route replace 10.255.0.0/24 via 192.168.2.1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# k3s reads its settings from /etc/rancher/k3s/config.yaml (one key per command-line flag), then every file in
# config.yaml.d in name order. kube-proxy runs in nftables mode on every node.
mkdir -p /etc/rancher/k3s/config.yaml.d
cat >/etc/rancher/k3s/config.yaml <<'Y'
server: https://192.168.1.10:6443
node-ip: 192.168.2.12
flannel-iface: eth1
token: pyite-lab-join
node-label: [topology.kubernetes.io/zone=rack2]
kube-proxy-arg: [conntrack-max-per-core=0, proxy-mode=nftables]
kubelet-arg: [eviction-hard=]
Y

# Start k3s unless it is already running. It logs to /var/log/k3s.log.
# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later, so the cluster comes back
# instead of staying down. Each exit goes to /var/log/pyite-keep.log ("k3s exited rc=N, restart #M"); after 5
# exits within 5 minutes it gives up, so a broken configuration still fails loudly, and touching
# /run/pyite-keep.stop makes it leave k3s down. Its command line still holds "k3s server" / "k3s agent", so the
# pgrep and pkill lines in this lab's scripts see it. It is written to a temporary file and moved into place,
# so running this script again never rewrites the copy a running pyite-keep reads.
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
# GOMEMLIMIT is Go's soft memory limit (go.dev/doc/gc-guide): k3s collects garbage harder before it grows past
# it, so a lab on a full machine is less likely to be the one the kernel's out-of-memory killer picks (#1618).
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=512MiB setsid nohup pyite-keep k3s agent >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Return once this node's kubelet has registered with the API server (#1558), up to 5 minutes.
for _ in $(seq 1 150); do
  kubectl --kubeconfig /var/lib/rancher/k3s/agent/kubelet.kubeconfig get node "$(hostname)" >/dev/null 2>&1 && break
  sleep 2
done

# The host's own firewall, kept by the server team in its own nftables table (kube-proxy keeps to "ip kube-proxy").
nft -f - <<'N'
table inet hostfw
delete table inet hostfw
table inet hostfw {
	chain forward {
		type filter hook forward priority filter - 5; policy accept;
		ip saddr 10.42.0.0/16 accept comment "from pods"
		ip daddr 10.42.0.0/16 ct state established,related accept comment "replies to pods"
		ip daddr 10.42.0.0/16 counter drop comment "pods are reached from the cluster only"
	}
}
N
