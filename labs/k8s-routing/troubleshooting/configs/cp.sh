#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.255.0.0/24 via 192.168.1.1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# No network plugin yet: flannel and k3s's policy controller are off, Calico is what you install. calico-node
# mounts /sys/fs with bidirectional propagation, so this node container's mounts must be shared first.
mount --make-rshared /
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Calico's images: containerd pulls quay.io's
# from it, and with --disable-default-registry-endpoint never from quay.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
[ -f /etc/rancher/k3s/registries.yaml ] || cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# Start k3s unless it is already running. It logs to /var/log/k3s.log. gateway-api-crd's Helm job needs an
# image that isn't here (#1480).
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
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --node-ip 192.168.1.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-default-registry-endpoint \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
    --kube-cloud-controller-manager-arg leader-elect=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi


# Calico and the tickets' workloads, set up once in the background: Calico from /opt/pyite (pool 10.42.0.0/16,
# node address on eth1), the full mesh off, each rack's nodes peering with their leaf, no encapsulation.
# The job's files are written only while it still has to run, and it deletes them when it ends (#1950). Its
# log, /var/log/pyite-tickets.log, gets one line: "tickets: applied <UTC time>" or "tickets: setup failed at
# <step>".
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-tickets.done ]; then
  cat > /root/pyite-tickets.yaml <<'YAML'
# Ticket 2 (team shop): the shop page on w1, at a fixed address the users' bookmarks point at.
apiVersion: v1
kind: Pod
metadata:
  name: shop
  annotations: {cni.projectcalico.org/ipAddrs: '["10.42.10.10"]'}
spec:
  nodeName: w1
  containers:
    - name: shop
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo shop > /www/index.html && exec httpd -f -p 80 -h /www"]
---
# Tickets 1 and 3 (team reports): the reports page on w2.
apiVersion: v1
kind: Pod
metadata:
  name: reports
  annotations: {cni.projectcalico.org/ipAddrs: '["10.42.20.20"]'}
spec:
  nodeName: w2
  containers:
    - name: reports
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo reports > /www/index.html && exec httpd -f -p 80 -h /www"]
YAML
  cat > /root/pyite-calico-bgp.yaml <<'YAML'
apiVersion: projectcalico.org/v3
kind: BGPConfiguration
metadata: {name: default}
spec: {nodeToNodeMeshEnabled: false, asNumber: 64512}
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack1-leaf}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack1'", peerIP: 192.168.1.1, asNumber: 65102}
---
apiVersion: projectcalico.org/v3
kind: BGPPeer
metadata: {name: rack2-leaf}
spec: {nodeSelector: "topology.kubernetes.io/zone == 'rack2'", peerIP: 192.168.2.1, asNumber: 65102}
YAML
  # The job's body goes to a file that deletes itself when it starts, so the process list shows only its path
  # (#1952).
  install -d -m 700 /run/pyite
  (umask 077; cat >/run/pyite/job.sh) <<'JOB'
rm -f "$0"
log=/var/log/pyite-tickets.log; : >"$log"; step=starting
fin() { rm -f /root/pyite-tickets.yaml /root/pyite-calico-bgp.yaml
  if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then echo "tickets: applied $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  else echo "tickets: setup failed at $step"; fi >"$log"; }
trap fin EXIT
step="waiting for nodes"
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] \
&& kubectl get serviceaccount default >/dev/null 2>&1 && break; sleep 2; done
step="installing Calico"
sed -e "s|# - name: CALICO_IPV4POOL_CIDR|- name: CALICO_IPV4POOL_CIDR|" \
    -e "s|#   value: \"192.168.0.0/16\"|  value: \"10.42.0.0/16\"|" /opt/pyite/calico.yaml |
  awk "/^            - name: IP\$/ { print \"            - name: IP_AUTODETECTION_METHOD\"; print \"              value: interface=eth1\" } { print }" >/root/calico.yaml
kubectl apply --server-side -f /root/calico.yaml
step="waiting for nodes to be Ready"
kubectl wait --for=condition=Ready node/cp node/w1 --timeout=300s || exit 1
step="configuring Calico"
for _ in $(seq 1 60); do calicoctl get ippool default-ipv4-ippool >/dev/null 2>&1 && break; sleep 3; done
calicoctl apply -f /root/pyite-calico-bgp.yaml
calicoctl patch ippool default-ipv4-ippool -p "{\"spec\":{\"ipipMode\":\"Never\",\"vxlanMode\":\"Never\"}}"
step="applying tickets"
kubectl apply -f /root/pyite-tickets.yaml && touch /var/lib/rancher/k3s/pyite-tickets.done
JOB
  setsid nohup bash /run/pyite/job.sh >/dev/null 2>&1 </dev/null &
fi
if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then rm -f /root/pyite-tickets.yaml /root/pyite-calico-bgp.yaml; fi

# Return only once the API server answers and all three nodes have registered (#1558): on a busy or slow
# machine k3s takes minutes to start, and the lab counts as started when this script ends (containerlab runs
# each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
