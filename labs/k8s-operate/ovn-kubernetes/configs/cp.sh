#!/usr/bin/env bash
# cp: the Kubernetes server (k3s) with no network plugin of its own: no flannel, no kube-proxy, no policy controller.
# OVN-Kubernetes takes all three jobs. Cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on leaf1.
set -euo pipefail
# containerlab makes its links 9500 bytes; this LAN is a standard 1500-byte Ethernet
ip link set eth1 mtu 1500 up
ip addr replace 192.168.1.10/24 dev eth1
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --node-ip 192.168.1.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= --kube-controller-manager-arg allocate-node-cidrs=false \
    --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
    --kube-cloud-controller-manager-arg leader-elect=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# OVN-Kubernetes v1.4.0 from its Helm chart, which reg serves as an OCI artifact (charts/ovn-kubernetes:1.4.0): Helm
# pulls it over plain HTTP and unpacks it to /root/charts, since the chart's defaults are in its own
# values-single-node-zone.yaml (it has no values.yaml). One zone per node (interconnect), the shared gateway on eth1. Pods get 10.42.0.0/16, a /24 per node; Services 10.43.0.0/16 (k3s's own ranges); pod MTU
# 1400, 100 less than the links' 1500, for the Geneve header.
cat >/root/ovnk-values.yaml <<'Y'
k8sAPIServer: https://192.168.1.10:6443
podNetwork: 10.42.0.0/16/24
serviceNetwork: 10.43.0.0/16
mtu: 1400
tags:
  ovnkube-identity: false
global:
  image:
    repository: ghcr.io/ovn-kubernetes/ovn-kubernetes/ovn-kube-ubuntu
    tag: release-1.4
  gatewayMode: shared
  gatewayOpts: "--gateway-interface=eth1 --gateway-nexthop=192.168.1.1"
  enableOvnKubeIdentity: false
  noSystemd: true
Y
if ! pgrep -f pyite-setup >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  setsid nohup bash -c ': pyite-setup
    set -x
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 2; done
    for _ in $(seq 1 30); do
      helm pull oci://192.168.1.5:5000/charts/ovn-kubernetes --version 1.4.0 --plain-http --untar --untardir /root/charts && break
      sleep 5
    done
    helm install ovn-kubernetes /root/charts/ovn-kubernetes -f /root/charts/ovn-kubernetes/values-single-node-zone.yaml \
      -f /root/ovnk-values.yaml
    kubectl wait --for=condition=Ready node --all --timeout=600s && touch /var/lib/rancher/k3s/pyite-setup.done' \
    >/var/log/pyite-setup.log 2>&1 </dev/null &
fi

# ovn-exec <node> <container> <command...>: run an OVN or OVS tool where it lives. Each node's ovnkube-node pod holds
# that node's databases and daemons (containers nb-ovsdb, sb-ovsdb, ovn-northd, ovnkube-controller, ovn-controller);
# its ovs-node pod runs Open vSwitch (container ovs-daemons). Same as kubectl -n ovn-kubernetes exec <pod> -c <container>.
cat >/usr/local/bin/ovn-exec <<'OE'
#!/bin/sh
[ $# -ge 3 ] || { echo "usage: ovn-exec <node> <container> <command...>" >&2; exit 2; }
n=$1 c=$2; shift 2
case $c in ovs-daemons) app=ovs-node ;; *) app=ovnkube-node ;; esac
p=$(kubectl -n ovn-kubernetes get pods --field-selector spec.nodeName="$n" -o name 2>/dev/null | grep "/$app-" | head -1)
[ -n "$p" ] || { echo "ovn-exec: no $app pod on $n" >&2; exit 1; }
exec kubectl -n ovn-kubernetes exec "$p" -c "$c" -- "$@"
OE
chmod 755 /usr/local/bin/ovn-exec
# podns <name>: the network namespace of this node's pod whose name starts with <name> (crictl reads the sandbox
# from containerd), for running the node's own tools (iputils ping with -M do) inside a pod.
cat >/usr/local/bin/podns <<'PODNS'
#!/bin/sh
id=$(crictl pods --name "^$1" --state ready -q 2>/dev/null | head -1)
[ -n "$id" ] || { echo "podns: no ready pod named $1* on $(hostname)" >&2; exit 1; }
pid=$(crictl inspectp -o json "$id" | jq -r '.info.pid')
echo "/proc/$pid/ns/net"
PODNS
chmod 755 /usr/local/bin/podns
mkdir -p /root/answers

# Return once the API server answers and both nodes have registered (#1558). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
