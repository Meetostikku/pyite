#!/usr/bin/env bash
# n1: k3s server (control plane and node) on the rack LAN, eth1 192.168.10.10, gateway r1 192.168.10.1.
# k3s's own flannel gives each node a /24 of pod addresses from 10.42.0.0/16; which backend flannel uses
# (vxlan, host-gw or wireguard-native) is the server's setting, flannel-backend in /etc/rancher/k3s/config.yaml.
set -euo pipefail
ip link set eth1 mtu 1500
ip link set eth1 up
ip addr replace 192.168.10.10/24 dev eth1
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
if [ ! -f /etc/rancher/k3s/config.yaml ]; then echo "flannel-backend: vxlan" >/etc/rancher/k3s/config.yaml; fi
exec env GOMEMLIMIT=1GiB pyite-keep k3s server --disable-default-registry-endpoint --node-ip 192.168.10.10 --flannel-iface eth1 --token pyite-lab-join \
  --disable-network-policy --cluster-cidr 10.42.0.0/16 --service-cidr 10.43.0.0/16 \
  --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
  --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
  --kube-controller-manager-arg allocate-node-cidrs=false \
  --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
  --kube-cloud-controller-manager-arg leader-elect=false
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

# hop-ip <node>: the address of the hop pod on that node (n1 has the cluster's kubeconfig).
cat >/usr/local/bin/hop-ip <<'HOPIP'
#!/bin/sh
kubectl get pods -l app=hop --field-selector "spec.nodeName=$1" -o jsonpath='{.items[0].status.podIP}'
HOPIP
chmod 755 /usr/local/bin/hop-ip

# pyite-repod <backend-type>: wait until all three nodes report that flannel backend and are Ready, then make the
# hop pods again (if they exist) so they get the backend's MTU. The solutions and runs use it; you type the steps.
cat >/usr/local/bin/pyite-repod <<'REPOD'
#!/bin/sh
want=${1%-native}   # the annotation says wireguard for wireguard-native
for _ in $(seq 1 120); do
  got=$(kubectl get nodes -o 'custom-columns=B:.metadata.annotations.flannel\.alpha\.coreos\.com/backend-type' --no-headers 2>/dev/null | sort -u | tr '\n' ' ')
  ready=$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready ')
  [ "$got" = "$want " ] && [ "$ready" = 3 ] && break
  sleep 2
done
[ "$got" = "$want " ] || { echo "pyite-repod: nodes report '$got', not $want" >&2; exit 1; }
kubectl get ds hop >/dev/null 2>&1 || exit 0
kubectl rollout restart ds/hop >/dev/null && kubectl rollout status ds/hop --timeout=180s
REPOD
chmod 755 /usr/local/bin/pyite-repod

# Pod subnets by node name (#470): the controller manager's allocator is off above, and this loop gives each
# node its own /24 once it has registered (n1 10.42.0.0/24, n2 10.42.1.0/24, n3 10.42.2.0/24). flannel on each
# node waits for spec.podCIDR before it starts.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in n1:0 n2:1 n3:2; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null &
fi

# Return only once the API server answers, the default service account exists and all three nodes are Ready
# (#1558): containerlab runs each node's script at the same time, so the agents join meanwhile. Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready ')" -ge 3 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
