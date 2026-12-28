#!/usr/bin/env bash
# w1: the Kubernetes agent (k3s), joined to cp; its network is OVN-Kubernetes's, as on cp.
# Cluster traffic on eth1 (192.168.1.11), gateway 192.168.1.1 on leaf1.
set -euo pipefail
# containerlab makes its links 9500 bytes; this LAN is a standard 1500-byte Ethernet
ip link set eth1 mtu 1500 up
ip addr replace 192.168.1.11/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Open vSwitch's kernel datapath is the kernel module openvswitch. A lab container has no /lib/modules to load it
# from, but asking the kernel for its generic netlink family (ovs_datapath) makes the kernel load it itself, from the
# VM's own modules. OVS's start script (ovs-ctl) then finds /sys/module/openvswitch and needs no modprobe.
genl ctrl get name ovs_datapath >/dev/null 2>&1 || true
[ -d /sys/module/openvswitch ] || echo "warning: the kernel module openvswitch did not load" >&2

# OVN-Kubernetes's pods mount /run/netns with bidirectional propagation: this node container's mounts must be shared.
mount --make-rshared /
# Paths OVN-Kubernetes's pods mount from the node: /run/netns with bidirectional propagation must exist and be a
# shared mount point of its own, as on a systemd host.
mkdir -p /run/netns /var/run/dbus /etc/kubernetes /var/run/k8s.cni.cncf.io/devinfo/dp /etc/cni/net.d /opt/cni/bin
# OVN-Kubernetes runs iptables as `chroot /host /usr/sbin/iptables` (its image's wrappers): the node has k3s's own
# iptables in /opt/k3s/bin/aux, so link them where the wrappers look.
for t in iptables iptables-save iptables-restore ip6tables ip6tables-save ip6tables-restore; do
  [ -e /usr/sbin/$t ] || ln -s /opt/k3s/bin/aux/$t /usr/sbin/$t
done
mountpoint -q /run/netns || mount --bind /run/netns /run/netns
mount --make-shared /run/netns
# The lab registry node reg (pyite/kube-ovn-images, 192.168.1.5) holds OVN-Kubernetes's image and its Helm chart: containerd pulls ghcr.io's
# from it, and with --disable-default-registry-endpoint never from ghcr.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  ghcr.io:
    endpoint: ["http://192.168.1.5:5000"]
Y

# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later (see labs/k8s-operate/packet-walk).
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
  GOMEMLIMIT=512MiB setsid nohup pyite-keep k3s agent --server https://192.168.1.10:6443 --node-ip 192.168.1.11 \
    --token pyite-lab-join --disable-default-registry-endpoint --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi
