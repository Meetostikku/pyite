#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1, cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1
ip route replace 192.168.0.0/16 via 192.168.1.1
ip route replace 10.255.0.0/24 via 192.168.1.1
ip route replace 198.51.100.0/24 via 192.168.1.1
# Natively routed pods: the other nodes' pod ranges through this rack's leaf (Cilium's BGP speaker only announces).
ip route replace 10.42.0.0/16 via 192.168.1.1 dev eth1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# No network plugin and no kube-proxy: flannel, k3s's policy controller and kube-proxy are off; Cilium (installed
# below) does the Services itself. Cilium's pods mount host paths with bidirectional propagation,
# so this node container's mounts must be shared first, and its eBPF programs and maps live in the BPF file
# system, which must be mounted (and shared) before the agent starts.
mount --make-rshared /
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mount --make-shared /sys/fs/bpf
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds Cilium's images and an iperf3 image: containerd
# pulls quay.io's and docker.io's from it, and with --disable-default-registry-endpoint never from quay.io itself (no internet at runtime).
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  quay.io:
    endpoint: ["http://192.168.1.5:5000"]
  docker.io:
    endpoint: ["http://192.168.1.5:5000"]
Y
# Start k3s unless it is already running. It logs to /var/log/k3s.log. gateway-api-crd's Helm job needs an
# image that isn't here (#1480).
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --token pyite-lab-join \
    --flannel-backend=none --disable-network-policy --disable-kube-proxy --disable-default-registry-endpoint \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kubelet-arg eviction-hard= \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Cilium and the tickets' workloads, set up once in the background: Cilium with Helm (native routing, BGP to the
# leaves, WireGuard, this site's /root/cluster.yaml), the BGP resources, the shop (web) on w2 and pod a on w1.
# This site's settings, written once: the tickets' changes to /root/cluster.yaml survive a restart.
[ -f /root/cluster.yaml ] || cat >/root/cluster.yaml <<'PYITE_EOF'
# This site's Cilium settings, on top of PYITE's base values (/opt/pyite/cilium-values.yaml) and its states for
# native routing with BGP (/opt/pyite/cilium/native.yaml) and WireGuard (/opt/pyite/cilium/wireguard.yaml).
# Change this file and run helm upgrade again to apply it:
#   helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
#     -f /opt/pyite/cilium/native.yaml -f /root/cluster.yaml
cluster:
  name: harbor
kubeProxyReplacement: false
PYITE_EOF
# The tickets' manifests are written only while the job still has to run, and it deletes them when it ends
# (#1950). Its log, /var/log/pyite-tickets.log, gets one line: "tickets: applied <UTC time>" or "tickets: setup
# failed at <step>".
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-tickets.done ]; then
  cat > /root/pyite-tickets.yaml <<'YAML'
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack1}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack1}}
  bgpInstances:
  - name: as64512
    localASN: 64512
    peers:
    - {name: leaf1, peerASN: 65101, peerAddress: 192.168.1.1, peerConfigRef: {name: fabric}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPClusterConfig
metadata: {name: rack2}
spec:
  nodeSelector: {matchLabels: {topology.kubernetes.io/zone: rack-2}}
  bgpInstances:
  - name: as64512
    localASN: 64512
    peers:
    - {name: leaf2, peerASN: 65102, peerAddress: 192.168.2.1, peerConfigRef: {name: fabric}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPPeerConfig
metadata: {name: fabric}
spec:
  families:
  - {afi: ipv4, safi: unicast, advertisements: {matchLabels: {advertise: bgp}}}
---
apiVersion: cilium.io/v2
kind: CiliumBGPAdvertisement
metadata: {name: pod-cidrs, labels: {advertise: bgp}}
spec:
  advertisements:
  - advertisementType: PodCIDR
---
# The shop: two web pods in rack 2, each serving its name at / and a 1 MiB file at /big.
apiVersion: apps/v1
kind: Deployment
metadata: {name: web}
spec:
  replicas: 2
  selector: {matchLabels: {app: web}}
  template:
    metadata: {labels: {app: web}}
    spec:
      nodeSelector: {topology.kubernetes.io/zone: rack2}
      containers:
      - name: web
        image: busybox:1.36.1
        command: [sh, -c, "mkdir -p /www && hostname > /www/index.html && head -c 1048576 /dev/zero > /www/big && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: web}
spec:
  type: NodePort
  selector: {app: web}
  ports:
  - {port: 80, targetPort: 80, nodePort: 30080, protocol: TCP}
---
# The operations team's test pod in rack 1.
apiVersion: v1
kind: Pod
metadata: {name: a, labels: {role: client}}
spec:
  nodeName: w1
  containers:
  - {name: a, image: busybox:1.36.1, command: [sleep, "1d"]}
YAML
  # The job's body goes to a file that deletes itself when it starts, so the process list shows only its path
  # (#1952).
  # In the job, the helm upgrade makes revision 2: a later upgrade made with the command in the header of
  # /root/cluster.yaml (Ticket 3).
  install -d -m 700 /run/pyite
  (umask 077; cat >/run/pyite/job.sh) <<'JOB'
rm -f "$0"
log=/var/log/pyite-tickets.log; : >"$log"; step=starting
fin() { rm -f /root/pyite-tickets.yaml
  if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then echo "tickets: applied $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  else echo "tickets: setup failed at $step"; fi >"$log"; }
trap fin EXIT
step="waiting for nodes"
for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] && break; sleep 2; done
step="installing Cilium"
helm status cilium -n kube-system >/dev/null 2>&1 ||
  helm install cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
    -f /opt/pyite/cilium/native.yaml -f /opt/pyite/cilium/wireguard.yaml -f /root/cluster.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
[ "$(helm history cilium -n kube-system | tail -n +2 | wc -l)" -ge 2 ] ||
  helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
    -f /opt/pyite/cilium/native.yaml -f /root/cluster.yaml
sleep 10
kubectl -n kube-system rollout status ds/cilium --timeout=600s
step="waiting for nodes to be Ready"
kubectl wait --for=condition=Ready node --all --timeout=300s
step="applying tickets"
for _ in $(seq 1 60); do kubectl get crd ciliumbgpclusterconfigs.cilium.io >/dev/null 2>&1 && break; sleep 3; done
kubectl apply -f /root/pyite-tickets.yaml && touch /var/lib/rancher/k3s/pyite-tickets.done
JOB
  setsid nohup bash /run/pyite/job.sh >/dev/null 2>&1 </dev/null &
fi
if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then rm -f /root/pyite-tickets.yaml; fi

# Hubble Relay and Hubble UI are ClusterIP Services: keep a port-forward to each on cp's loopback, so `hubble`
# on cp reaches Relay at its default address (localhost:4245) and the lab's Hubble UI web page (cp:12000)
# opens through PYITE's page proxy. Each loop waits for its Service and starts again if it stops.
pf() {   # pf <service> <local port>:<service port>
  setsid nohup sh -c "while :; do kubectl -n kube-system port-forward --address 127.0.0.1 svc/$1 $2 >/dev/null 2>&1; sleep 3; done" \
    >/dev/null 2>&1 </dev/null & # leak-ok
}
pgrep -f "port-forward --address 127.0.0.1 svc/hubble-relay" >/dev/null || pf hubble-relay 4245:80
pgrep -f "port-forward --address 127.0.0.1 svc/hubble-ui" >/dev/null || pf hubble-ui 12000:80

# Return only once the API server answers, all three nodes have registered and the default service account
# exists (#1558): on a busy machine k3s takes minutes to start, and the lab counts as started when this script
# ends (containerlab runs each node's script at the same time, so w1 and w2 join meanwhile). Up to 5 minutes.
# The nodes stay NotReady until Cilium is installed: don't wait for Ready.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
