#!/usr/bin/env bash
# cp: the cluster's Kubernetes server (k3s with its defaults: flannel VXLAN, kube-proxy in iptables mode, CoreDNS),
# cluster traffic on eth1 (192.168.1.10). Every node resolves names outside the cluster through dns (192.168.1.53):
# k3s's --resolv-conf gives the kubelet that file, so CoreDNS (dnsPolicy Default) forwards to it.
# It also sets up what the lab starts from: the shop namespace with its report job and its web pod, and the
# coredns-custom ConfigMap the platform team wrote for the company's own zone, corp.example.
set -euo pipefail
ip link set eth1 up
ip addr replace 192.168.1.10/24 dev eth1

# cgroup v2 allows controllers (memory, cpu) only on cgroups with no processes of their own, so
# move this node's processes into a child cgroup "init" and hand the controllers down to the
# kubelet, as the official rancher/k3s image does.
if [ -f /sys/fs/cgroup/cgroup.controllers ] && [ ! -d /sys/fs/cgroup/init ]; then
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null || true
  sed -e "s/ / +/g" -e "s/^/+/" </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi
mount --make-rshared /

# The name server every node (and so CoreDNS and NodeLocal DNSCache) uses for names outside the cluster.
printf 'nameserver 192.168.1.53\n' >/etc/pyite-resolv.conf
# The lab registry node reg (pyite/kube-images, 192.168.1.5) holds the images k3s doesn't carry: NodeLocal
# DNSCache (registry.k8s.io), the Gateway API echo server (registry.k8s.io) and PYITE's debug toolbox (pyite.test,
# a name reserved for testing, RFC 2606). With --disable-default-registry-endpoint nothing is pulled from the internet.
mkdir -p /etc/rancher/k3s
cat >/etc/rancher/k3s/registries.yaml <<'Y'
mirrors:
  registry.k8s.io:
    endpoint: ["http://192.168.1.5:5000"]
  pyite.test:
    endpoint: ["http://192.168.1.5:5000"]
Y

# k3s can exit on a loaded machine (#1618): pyite-keep starts it again 3 s later, and gives up after 5 exits
# within 5 minutes (each exit goes to /var/log/pyite-keep.log). Written to a temporary file and moved into place.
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
# GOMEMLIMIT is Go's soft memory limit (go.dev/doc/gc-guide): k3s collects garbage harder before it grows past it.
if ! pgrep -f "k3s (server|agent)" >/dev/null; then
  GOMEMLIMIT=1GiB setsid nohup pyite-keep k3s server --kube-controller-manager-arg leader-elect=false --kube-scheduler-arg leader-elect=false --kube-cloud-controller-manager-arg leader-elect=false --node-ip 192.168.1.10 --flannel-iface eth1 --token pyite-lab-join \
    --resolv-conf /etc/pyite-resolv.conf --disable-default-registry-endpoint \
    --disable traefik,metrics-server,local-storage,servicelb,gateway-api-crd --write-kubeconfig-mode 644 \
    --kube-proxy-arg conntrack-max-per-core=0 --kubelet-arg eviction-hard= \
    --kube-controller-manager-arg allocate-node-cidrs=false \
    >>/var/log/k3s.log 2>&1 </dev/null &
fi

# Pod subnets by node name (#470), as in platform-kubernetes: cp 10.42.0.0/24, w1 10.42.1.0/24.
if ! pgrep -f pyite-podcidr >/dev/null; then
  setsid nohup bash -c ': pyite-podcidr; for _ in $(seq 1 600); do left=0
    for n in cp:0 w1:1; do c=$(kubectl get node ${n%:*} -o jsonpath={.spec.podCIDR} 2>/dev/null) || { left=1; continue; }
      [ -n "$c" ] || kubectl patch node ${n%:*} -p "{\"spec\":{\"podCIDR\":\"10.42.${n#*:}.0/24\",\"podCIDRs\":[\"10.42.${n#*:}.0/24\"]}}" >/dev/null 2>&1 || left=1
    done; [ $left = 0 ] && break; sleep 1; done' >/dev/null 2>&1 </dev/null &
fi

# What the lab starts from, written once.
if [ ! -f /root/pyite-shop.yaml ]; then
  cat >/root/pyite-shop.yaml <<'Y'
apiVersion: v1
kind: Namespace
metadata: {name: shop}
---
# The report job: every 10 seconds it looks up the partner API it sends its reports to, as many applications do
# before each call. It runs PYITE's toolbox image (Alpine's musl resolver, dig, curl, tcpdump), on cp.
apiVersion: apps/v1
kind: Deployment
metadata: {name: report, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: report}}
  template:
    metadata: {labels: {app: report}}
    spec:
      nodeSelector: {kubernetes.io/hostname: cp}
      containers:
        - name: report
          image: pyite.test/toolbox:1
          env: [{name: API_HOST, value: api.example.net}]
          command: ["sh", "-c", "while :; do getent hosts \"$API_HOST\" >/tmp/last || echo failed >/tmp/last; sleep 10; done"]
---
# The web pod: the Gateway API project's echo server, a single Go program in an image with no shell and no tools,
# on w1.
apiVersion: apps/v1
kind: Deployment
metadata: {name: web, namespace: shop}
spec:
  replicas: 1
  selector: {matchLabels: {app: web}}
  template:
    metadata: {labels: {app: web}}
    spec:
      nodeSelector: {kubernetes.io/hostname: w1}
      containers:
        - name: web
          image: registry.k8s.io/gateway-api/echo-basic:v1.5.1
          env:
            - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
            - {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
---
apiVersion: v1
kind: Service
metadata: {name: web, namespace: shop}
spec:
  selector: {app: web}
  ports: [{name: http, port: 80, targetPort: 3000}]
---
# The platform team's configuration for the company's own zone: corp.example is known only to the company's
# DNS server, 192.168.1.54.
apiVersion: v1
kind: ConfigMap
metadata: {name: coredns-custom, namespace: kube-system}
data:
  corp.conf: |
    corp.example:53 {
        errors
        cache 30
        forward . 192.168.1.54
    }
Y
fi

# In the background, once both nodes are Ready: the shop and the platform team's ConfigMap. Its log:
# /var/log/pyite-setup.log.
if ! pgrep -f pyite-setup >/dev/null && [ ! -f /var/lib/rancher/k3s/pyite-setup.done ]; then
  setsid nohup bash -c ': pyite-setup
    set -x
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    for _ in $(seq 1 240); do [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] && break; sleep 2; done
    kubectl wait --for=condition=Ready node --all --timeout=300s
    for _ in $(seq 1 30); do kubectl apply -f /root/pyite-shop.yaml && break; sleep 3; done
    kubectl wait --for=condition=Available deploy --all -A --timeout=300s && touch /var/lib/rancher/k3s/pyite-setup.done' \
    >/var/log/pyite-setup.log 2>&1 </dev/null &
fi

# Return only once the API server answers, both nodes have registered and the default service account exists
# (#1558): the lab counts as started when this script ends. Up to 5 minutes.
for _ in $(seq 1 150); do
  [ "$(kubectl get --raw=/readyz 2>/dev/null)" = ok ] && [ "$(kubectl get nodes --no-headers 2>/dev/null | wc -l)" -ge 2 ] &&
    kubectl get serviceaccount default >/dev/null 2>&1 && break
  sleep 2
done
