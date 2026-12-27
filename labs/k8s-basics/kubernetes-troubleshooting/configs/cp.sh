#!/usr/bin/env bash
# cp: Kubernetes control plane (k3s) in rack1 (platform-kubernetes-troubleshooting: also applies the tickets' workloads), cluster traffic on eth1 (192.168.1.10), gateway 192.168.1.1 on its leaf.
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

# Start k3s unless it is already running. It logs to /var/log/k3s.log. gateway-api-crd (new in k3s 1.37) is
# a Helm job whose image isn't in pyite/kube, so it would try to pull from the internet (#1480); the ingress
# lab installs the pinned Gateway API CRDs from /opt/pyite instead.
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
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --node-ip 192.168.1.10 --flannel-iface eth1 --token pyite-lab-join \
    --node-label topology.kubernetes.io/zone=rack1 \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg allocate-node-cidrs=false \
    --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false \
    --kube-cloud-controller-manager-arg leader-elect=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod subnets by node name (#470). A default cluster's controller manager gives each node the next free
# /24 as it registers, so w1 and w2 could swap, and a race in that allocator sometimes skipped 10.42.2.0/24
# (w2 got 10.42.3.0/24). Its allocator is off above; this loop gives each node its own /24 instead, once,
# as soon as the node has registered. flannel on each node waits for spec.podCIDR before it starts.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in cp:0 w1:1 w2:2; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null & # leak-ok
fi

# The tickets' workloads (platform-kubernetes-troubleshooting), applied once the three nodes are Ready.
# CoreDNS is kept on cp so that every pod can resolve names whichever ticket is still open.
# The tickets' manifests are written only while the job still has to run, and it deletes them when it ends
# (#1950). Its log, /var/log/pyite-tickets.log, gets one line: "tickets: applied <UTC time>" or "tickets: setup
# failed at <step>".
if ! pgrep -f /run/pyite/job.sh >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-tickets.done ]; then
  cat > /root/pyite-tickets.yaml <<'YAML'
# The workloads of the three tickets, applied by cp.sh once the cluster is up.
# Ticket 1 (team batch): the batch job on w2 reads from the cache on w1.
apiVersion: v1
kind: Namespace
metadata: {name: batch}
---
apiVersion: v1
kind: Pod
metadata: {name: cache, namespace: batch, labels: {app: cache}}
spec:
  nodeName: w1
  containers:
    - name: cache
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo cache > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Pod
metadata: {name: report, namespace: batch, labels: {app: report}}
spec:
  nodeName: w2
  containers:
    - name: report
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
# Ticket 2 (team shop): the orders pod calls the shop Service by name.
apiVersion: v1
kind: Namespace
metadata: {name: shop}
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: shop, namespace: shop}
spec:
  replicas: 2
  selector: {matchLabels: {app: shop-web}}
  template:
    metadata: {labels: {app: shop-web, tier: web}}
    spec:
      nodeSelector: {kubernetes.io/hostname: cp}
      containers:
        - name: web
          image: busybox:1.36.1
          command: ["sh", "-c", "mkdir -p /www && echo shop > /www/index.html && exec httpd -f -p 80 -h /www"]
          readinessProbe: {tcpSocket: {port: 80}, periodSeconds: 2}
---
apiVersion: v1
kind: Service
metadata: {name: shop, namespace: shop}
spec:
  selector: {app: shop}
  ports:
    - {name: http, port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata: {name: orders, namespace: shop, labels: {app: orders}}
spec:
  nodeName: cp
  containers:
    - name: orders
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
# Ticket 3 (team pay): the frontend calls the api Service by name.
apiVersion: v1
kind: Namespace
metadata: {name: pay}
---
apiVersion: v1
kind: Pod
metadata: {name: api, namespace: pay, labels: {app: api}}
spec:
  nodeName: cp
  containers:
    - name: api
      image: busybox:1.36.1
      command: ["sh", "-c", "mkdir -p /www && echo api > /www/index.html && exec httpd -f -p 80 -h /www"]
---
apiVersion: v1
kind: Service
metadata: {name: api, namespace: pay}
spec:
  selector: {app: api}
  ports:
    - {port: 80, targetPort: 80, protocol: TCP}
---
apiVersion: v1
kind: Pod
metadata: {name: frontend, namespace: pay, labels: {app: frontend}}
spec:
  nodeName: cp
  containers:
    - name: frontend
      image: busybox:1.36.1
      command: ["sleep", "infinity"]
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: frontend-egress, namespace: pay}
spec:
  podSelector:
    matchLabels: {app: frontend}
  policyTypes: [Egress]
  egress:
    - to:
        - podSelector:
            matchLabels: {app: api}
      ports:
        - {protocol: TCP, port: 80}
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
for _ in $(seq 1 240); do kubectl get node cp w1 w2 >/dev/null 2>&1 && break; sleep 2; done
step="waiting for nodes to be Ready"
kubectl wait --for=condition=Ready node/cp node/w1 node/w2 --timeout=240s || exit 1
step="placing CoreDNS"
for _ in $(seq 1 60); do kubectl -n kube-system get deploy coredns >/dev/null 2>&1 && break; sleep 2; done
kubectl -n kube-system patch deploy coredns --type merge -p "{\"spec\":{\"template\":{\"spec\":{\"nodeSelector\":{\"kubernetes.io/hostname\":\"cp\"}}}}}"
step="applying tickets"
kubectl apply -f /root/pyite-tickets.yaml && touch /var/lib/rancher/k3s/pyite-tickets.done
JOB
  setsid nohup bash /run/pyite/job.sh >/dev/null 2>&1 </dev/null &
fi
if [ -f /var/lib/rancher/k3s/pyite-tickets.done ]; then rm -f /root/pyite-tickets.yaml; fi

# Return only once the API server answers, the default service account exists (pods are refused until it does)
# and all three nodes have registered (#1558): on a busy or slow machine k3s takes minutes to start, and the
# lab counts as started when this script ends (containerlab runs each node's script at the same time, so the
# other nodes join meanwhile). Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 3 ] \
    && kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
