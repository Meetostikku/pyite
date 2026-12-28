#!/usr/bin/env bash
# n2: k3s agent on the rack LAN next to n1, eth1 192.168.10.11, gateway r1 192.168.10.1.
# k3s's own flannel gives each node a /24 of pod addresses from 10.42.0.0/16; which backend flannel uses
# (vxlan, host-gw or wireguard-native) is the server's setting, flannel-backend in /etc/rancher/k3s/config.yaml.
set -euo pipefail
ip link set eth1 mtu 1500
ip link set eth1 up
ip addr replace 192.168.10.11/24 dev eth1
ip route replace 192.168.20.0/24 via 192.168.10.1                # the other node LAN, through r1
ip route replace 10.0.0.0/8 via 192.168.10.1 metric 4000   # anything else in 10/8 (pod addresses no route covers) goes to r1
sysctl -qw net.ipv4.ip_forward=1

# cgroup v2 allows controllers only on cgroups with no processes of their own: move this node's processes
# into a child cgroup "init" and hand the controllers down to the kubelet, as the rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later. Each exit goes to
# /var/log/pyite-keep.log; after 5 exits within 5 minutes it gives up; /run/pyite-keep.stop makes it leave k3s down.
mkdir -p /usr/local/bin /etc/pyite /etc/rancher/k3s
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

# The lab registry node reg (pyite/kube-images, 192.168.10.5 on r1's bridge) holds Whereabouts' image
# (ghcr.io/k8snetworkplumbingwg/whereabouts, the whereabouts step). With --disable-default-registry-endpoint k3s
# pulls only through the mirror, never from the internet.
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  ghcr.io:
    endpoint: ["http://192.168.10.5:5000"]
Y

# How this node starts k3s (GOMEMLIMIT is Go's soft memory limit, go.dev/doc/gc-guide). It logs to /var/log/k3s.log.
cat >/etc/pyite/k3s-start.sh <<'START'
exec env GOMEMLIMIT=512MiB pyite-keep k3s agent --disable-default-registry-endpoint --server https://192.168.10.10:6443 --node-ip 192.168.10.11 --flannel-iface eth1 \
  --token pyite-lab-join --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard=
START

# pyite-k3s restart: stop this node's k3s and start it again with the same command line. k3s reads
# /etc/rancher/k3s/config.yaml again as it starts. The pods keep running meanwhile: their containers belong to
# containerd's shims, not to k3s.
cat >/usr/local/bin/pyite-k3s <<'K3S'
#!/bin/sh
[ "$1" = restart ] || { echo "usage: pyite-k3s restart" >&2; exit 2; }
touch /run/pyite-keep.stop
pkill -f "k3s (server|agent)" 2>/dev/null
for _ in $(seq 1 60); do pgrep -f "k3s (server|agent)" >/dev/null || break; sleep 1; done
rm -f /run/pyite-keep.stop
setsid nohup sh /etc/pyite/k3s-start.sh >>/var/log/k3s.log 2>&1 </dev/null &
echo "k3s restarting; follow it with: tail -f /var/log/k3s.log"
K3S
chmod 755 /usr/local/bin/pyite-k3s

# flannel-backend <vxlan|host-gw|wireguard-native>: the backend switch of this lab, the same steps the host-gw
# lab has you type. On n1 it writes flannel-backend in k3s's config file; on every node it removes what the
# other backends left behind (the vxlan device flannel.1, the WireGuard device flannel-wg, host-gw's routes to
# other nodes' pod /24s through eth1), then restarts k3s, whose flannel builds the new backend.
cat >/usr/local/bin/flannel-backend <<'FB'
#!/bin/sh
case "$1" in vxlan|host-gw|wireguard-native) ;; *) echo "usage: flannel-backend vxlan|host-gw|wireguard-native" >&2; exit 2;; esac
if [ "$(hostname)" = n1 ]; then
  echo "flannel-backend: $1" >/etc/rancher/k3s/config.yaml
fi
pyite-k3s restart
# after the restart: the old backend, while it still runs, can make its device again
[ "$1" = vxlan ] || ip link del flannel.1 2>/dev/null
[ "$1" = wireguard-native ] || ip link del flannel-wg 2>/dev/null
[ "$1" = host-gw ] || ip -4 route show root 10.42.0.0/16 | grep ' via 192[.]168[.]' | cut -d' ' -f1 | while read -r p; do ip route del "$p" dev eth1 2>/dev/null; done
exit 0
FB
chmod 755 /usr/local/bin/flannel-backend

# podns <name>: the network namespace of this node's pod whose name starts with <name> (crictl reads the
# sandbox from containerd), for running the node's own tools, such as ping and iperf3, inside the pod.
cat >/usr/local/bin/podns <<'PODNS'
#!/bin/sh
id=$(crictl pods --name "^$1" --state ready -q 2>/dev/null | head -1)
[ -n "$id" ] || { echo "podns: no ready pod named $1* on $(hostname)" >&2; exit 1; }
pid=$(crictl inspectp -o json "$id" | jq -r '.info.pid')
echo "/proc/$pid/ns/net"
PODNS
chmod 755 /usr/local/bin/podns

if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  setsid nohup sh /etc/pyite/k3s-start.sh >>/var/log/k3s.log 2>&1 </dev/null &
fi
