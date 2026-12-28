#!/usr/bin/env bash
# n1: the k3s server of a two-node cluster on the cluster LAN (eth1 192.168.10.10). k3s runs no network plugin
# of its own (--flannel-backend=none): the platform team's CNI configuration below gives each node a bridge,
# cni0, and a /24 of pod addresses from host-local; each node routes to the other's /24.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.10.10/24 dev eth1
sysctl -qw net.ipv4.ip_forward=1
ip route replace 10.42.1.0/24 via 192.168.10.11   # n2's pods
mkdir -p /etc/cni/net.d
cat >/etc/cni/net.d/10-podnet.conflist <<'JSON'
{
  "cniVersion": "1.0.0",
  "name": "podnet",
  "plugins": [
    {
      "type": "bridge",
      "bridge": "cni0",
      "isGateway": true,
      "ipMasq": false,
      "hairpinMode": true,
      "ipam": {
        "type": "host-local",
        "ranges": [[{"subnet": "10.42.0.0/24", "rangeStart": "10.42.0.10", "rangeEnd": "10.42.0.16"}]],
        "routes": [{"dst": "0.0.0.0/0"}]
      }
    },
    {"type": "portmap", "capabilities": {"portMappings": true}}
  ]
}
JSON

# cgroup v2 allows controllers only on cgroups with no processes of their own: move this node's processes
# into a child cgroup "init" and hand the controllers down to the kubelet, as the rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# Start k3s unless it is already running. It logs to /var/log/k3s.log.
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --node-ip 192.168.10.10 --token pyite-lab-join --flannel-backend=none \
    --disable-network-policy --cluster-cidr 10.42.0.0/16 --service-cidr 10.43.0.0/16 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
    --kube-cloud-controller-manager-arg leader-elect=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# The tickets' workloads, applied once both nodes are Ready. CoreDNS is kept on n1. shop (labeled pyite-order:
# late) goes last, once CoreDNS and probe are running.
# The tickets' manifests are written only while the job still has to run, and it deletes them when it ends
# (#1950). Its log, /var/log/pyite-tickets.log, gets one line: "tickets: applied <UTC time>" or "tickets: setup
# failed at <step>".
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-tickets.done ]; then
  cat > /root/pyite-tickets.yaml <<'YAML'
# Ticket 1 (team edge): the edge page, published on n2's port 8080 for the outside world.
apiVersion: v1
kind: Namespace
metadata: {name: edge}
---
apiVersion: v1
kind: Pod
metadata: {name: edge, namespace: edge}
spec:
  nodeName: n2
  containers:
    - name: edge
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo edge > /www/index.html && exec httpd -f -p 80 -h /www"]
      ports: [{containerPort: 80, hostPort: 8080}]
---
# Ticket 2 (team shop): eight shop replicas on n1.
apiVersion: v1
kind: Namespace
metadata: {name: shop, labels: {pyite-order: late}}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: shop, namespace: shop, labels: {pyite-order: late}}
spec:
  replicas: 8
  selector: {matchLabels: {app: shop}}
  template:
    metadata: {labels: {app: shop}}
    spec:
      nodeSelector: {kubernetes.io/hostname: n1}
      containers:
        - name: shop
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && hostname > /www/index.html && exec httpd -f -p 80 -h /www"]
---
# Ticket 3 (team reports): the probe pod on n1 fetches a page from the lab server outside the cluster.
apiVersion: v1
kind: Namespace
metadata: {name: reports}
---
apiVersion: v1
kind: Pod
metadata: {name: probe, namespace: reports}
spec:
  nodeName: n1
  containers:
    - {name: probe, image: busybox:1.36.1, command: ["sleep", "infinity"]}
YAML
  # The job's body goes to a file that deletes itself when it starts, so the process list shows only its path
  # (#1952).
  install -d -m 700 /run/pyite
  (umask 077; cat >/run/pyite/job.sh) <<'JOB'
rm -f "$0"
log=/var/log/pyite-tickets.log; : >"$log"; step=starting
fin() { rm -f /root/pyite-tickets.yaml
  if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then echo "tickets: applied $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  else echo "tickets: setup failed at $step"; fi >"$log"; }
trap fin EXIT
step="waiting for nodes"
for _ in $(seq 1 240); do kubectl get node n1 n2 >/dev/null 2>&1 && break; sleep 2; done
step="waiting for nodes to be Ready"
kubectl wait --for=condition=Ready node/n1 node/n2 --timeout=240s || exit 1
step="placing CoreDNS"
for _ in $(seq 1 60); do kubectl -n kube-system get deploy coredns >/dev/null 2>&1 && break; sleep 2; done
kubectl -n kube-system patch deploy coredns --type merge -p "{\"spec\":{\"template\":{\"spec\":{\"nodeSelector\":{\"kubernetes.io/hostname\":\"n1\"}}}}}"
kubectl -n kube-system rollout status deploy/coredns --timeout=180s
step="applying tickets"
kubectl apply -f /root/pyite-tickets.yaml -l "!pyite-order"
kubectl -n reports wait --for=condition=Ready pod/probe --timeout=180s
kubectl apply -f /root/pyite-tickets.yaml -l pyite-order=late && touch /var/lib/rancher/k3s/pyite-tickets.done
JOB
  setsid nohup bash /run/pyite/job.sh >/dev/null 2>&1 </dev/null &
fi
if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then rm -f /root/pyite-tickets.yaml; fi

# Return only once the API server answers, the default service account exists (pods are refused until it does)
# and both nodes have registered (#1558): on a busy or slow machine k3s takes minutes to start, and the lab
# counts as started when this script ends (containerlab runs each node's script at the same time, so the other
# nodes join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
